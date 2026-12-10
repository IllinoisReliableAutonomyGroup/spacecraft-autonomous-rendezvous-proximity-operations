# verify.jl -- reachability of the simplified docking benchmark with ReachabilityAnalysis.jl (JuliaReach).
#
# Usage:
#   julia --project=. verify.jl [--out DIR] [--transitions FILE]
#
# The discrete logic is time-triggered (the clocks are deterministic), so the run is sequential over the
# segments of the schedule (ground updates at t = 900, 1800, 2700; NMT -> Docking at 1800). At a segment end
# the time-point set is taken exactly, and the error reset is the linear projection that zeroes the e block
# followed by the Minkowski sum with the fresh error box (on a zonotope: zero the e rows of the generators,
# append the six box generators).
#
# The flow is u = sat_25(w), w = g (target - (x + e)). Each 1 s step is certified in one of three regimes,
# using sound bounds on ||w||_2 over the step's time-interval reach set (zonotope: value at the center plus
# the sum of the 2-norms of the generator contributions; the lower bound subtracts that sum):
#   linear     -- upper bound <= 25: the linear closed loop (GLGM06 or BOX flowpipe);
#   saturated  -- lower bound  > 25: the nonlinear field with u = 25 w/||w|| (TMJets Taylor models on the
#                 12-dimensional (x, e) subsystem; r is a point and constant in Docking); the Taylor-model
#                 flowpipe is kept only up to the first step whose lower bound is not above 25;
#   straddle   -- otherwise: the linear flow with a bounded disturbance d = sat(w) - w, ||d||_2 <= ub - 25
#                 (one 1 s step at a time; the bound is iterated to consistency with the step's reach set).
# NMT never leaves the linear regime; Docking is saturated from 1800 to about 1873, straddles until about 1889
# and is linear afterwards.
#
# --transitions FILE: JSON {"switch_time": 1800, "reset_times": [900, 1800, 2700]} overriding the schedule.
#
# Outputs (in DIR): reach_hull.csv (row t = 0..3599: bounds of the 18 coordinates over the time-interval reach
# sets of the step [t, t+1]), reach_points.csv (time-point sets at t = 0..3600), diam.csv (per step: 18-state
# L1 diameter, infinity-norm width, ||w|| bounds, regime), result.json.

include(joinpath(@__DIR__, "model.jl"))
using ReachabilityAnalysis
using JSON
using Statistics
const RA = ReachabilityAnalysis

const Bw = [B; zeros(12, 3)]           # disturbance enters like the thrust
const idx_xe = vcat(1:6, 13:18)        # (x, e) coordinates inside z

# ---------------------------------------------------------------- bounds and helpers
"Upper and lower bound on ||C z||_2 over a zonotopic set."
function w_bounds(C::AbstractMatrix, X::AbstractZonotope)
    c = norm(C * center(X))
    s = 0.0
    G = genmat(X)
    for j in 1:size(G, 2)
        s += norm(C * view(G, :, j))
    end
    return c + s, max(c - s, 0.0)
end
w_bounds(C::AbstractMatrix, X::LazySet) = w_bounds(C, box_approximation(X))

function dropzeros(Z::Zonotope)
    G = genmat(Z)
    keep = [!iszero(view(G, :, j)) for j in 1:size(G, 2)]
    return Zonotope(center(Z), G[:, keep])
end

"Accumulator of per-step hulls (steps [t, t+1], t = 0..T-1) and time-point boxes (t = 0..T)."
struct Acc
    lo::Matrix{Float64}
    hi::Matrix{Float64}
    ub::Vector{Float64}
    lb::Vector{Float64}
    rho::Vector{Float64}        # disturbance radius used on straddle steps
    phase::Vector{Symbol}
    plo::Matrix{Float64}
    phi::Matrix{Float64}
end
function Acc(T::Int)
    return Acc(fill(Inf, 18, T), fill(-Inf, 18, T), zeros(T), fill(Inf, T), zeros(T), fill(:none, T),
               fill(NaN, 18, T + 1), fill(NaN, 18, T + 1))
end

function add_step!(acc::Acc, j::Int, X::LazySet, C::AbstractMatrix, phase::Symbol)
    H = box_approximation(X)
    @views acc.lo[:, j + 1] .= min.(acc.lo[:, j + 1], low(H))
    @views acc.hi[:, j + 1] .= max.(acc.hi[:, j + 1], high(H))
    u, l = w_bounds(C, X)
    acc.ub[j + 1] = max(acc.ub[j + 1], u)
    acc.lb[j + 1] = min(acc.lb[j + 1], l)
    acc.phase[j + 1] = phase
    return acc
end

function set_point!(acc::Acc, t::Int, Z::LazySet)
    H = box_approximation(Z)
    acc.plo[:, t + 1] .= low(H)
    acc.phi[:, t + 1] .= high(H)
    return acc
end

# ---------------------------------------------------------------- linear regime
"""
    linear_phase!(acc, Z, t0, t1, mode, make_alg; check_clamp)

Linear flowpipe from the time-point zonotope `Z` at `t0` to `t1`. With `check_clamp`, steps are accepted only
up to the first 1 s step whose ||w|| upper bound exceeds u_limit. Returns the time-point set and time reached.
"""
function linear_phase!(acc::Acc, Z::Zonotope, t0::Float64, t1::Float64, mode::Symbol, make_alg;
                       check_clamp::Bool=true)
    M = closed_loop_matrix(mode)
    C = control_matrix(mode)
    alg = make_alg()
    δ = alg.δ
    len = t1 - t0
    nsteps = round(Int, len)
    sol = solve(IVP(LinearContinuousSystem(M), Z); NSTEPS=round(Int, len / δ), alg=alg)
    F = flowpipe(sol)
    # per-step upper bounds first (to find where the linear model stops being certified)
    ubs = zeros(nsteps)
    spans = Vector{Tuple{Int,Int}}(undef, length(F))
    for k in 1:length(F)
        a, b = tstart(F[k]), tend(F[k])
        if a >= len - 1e-6
            spans[k] = (1, 0)
            continue
        end
        j0 = max(floor(Int, a + 1e-6), 0)
        j1 = min(ceil(Int, b - 1e-6) - 1, nsteps - 1)
        spans[k] = (j0, j1)
        u = w_bounds(C, set(F[k]))[1]
        for j in j0:j1
            ubs[j + 1] = max(ubs[j + 1], u)
        end
    end
    stop = nsteps
    if check_clamp
        v = findfirst(>(u_limit), ubs)
        v === nothing || (stop = v - 1)
    end
    for k in 1:length(F)
        j0, j1 = spans[k]
        j1 = min(j1, stop - 1)
        for j in j0:j1
            add_step!(acc, Int(t0) + j, set(F[k]), C, :linear)
        end
    end
    # time-point sets by exact propagation
    Φ1 = exp(M)
    Zk = Z
    for k in 0:(stop - 1)
        set_point!(acc, Int(t0) + k, Zk)
        Zk = Zonotope(Φ1 * center(Zk), Φ1 * genmat(Zk))
    end
    set_point!(acc, Int(t0) + stop, Zk)
    return Zk, t0 + stop
end

# ---------------------------------------------------------------- saturated regime (TMJets)
# 12-dimensional state (x, e) plus padding variables with zero derivative (one Taylor variable per generator).
function f_sat!(dz, z, p, t)
    w1 = -(g[1, 1] * (z[1] + z[7]) + g[1, 2] * (z[2] + z[8]) + g[1, 3] * (z[3] + z[9]) +
           g[1, 4] * (z[4] + z[10]) + g[1, 5] * (z[5] + z[11]) + g[1, 6] * (z[6] + z[12]))
    w2 = -(g[2, 1] * (z[1] + z[7]) + g[2, 2] * (z[2] + z[8]) + g[2, 3] * (z[3] + z[9]) +
           g[2, 4] * (z[4] + z[10]) + g[2, 5] * (z[5] + z[11]) + g[2, 6] * (z[6] + z[12]))
    w3 = -(g[3, 1] * (z[1] + z[7]) + g[3, 2] * (z[2] + z[8]) + g[3, 3] * (z[3] + z[9]) +
           g[3, 4] * (z[4] + z[10]) + g[3, 5] * (z[5] + z[11]) + g[3, 6] * (z[6] + z[12]))
    s = u_limit / sqrt(w1^2 + w2^2 + w3^2)
    dz[1] = z[4]
    dz[2] = z[5]
    dz[3] = z[6]
    dz[4] = 3 * n_mm^2 * z[1] + 2 * n_mm * z[5] + s * w1 / m_sat
    dz[5] = -2 * n_mm * z[4] + s * w2 / m_sat
    dz[6] = -n_mm^2 * z[3] + s * w3 / m_sat
    dz[7] = z[10]
    dz[8] = z[11]
    dz[9] = z[12]
    dz[10] = 3 * n_mm^2 * z[7] + 2 * n_mm * z[11]
    dz[11] = -2 * n_mm * z[10]
    dz[12] = -n_mm^2 * z[9]
    for k in 13:length(z)
        dz[k] = zero(z[k])
    end
    return dz
end

"Embed a (padded) (x, e) zonotope into the 18-dimensional state with the constant reference r."
function embed18(Z::Zonotope, r_const::AbstractVector)
    c = center(Z)
    G = genmat(Z)
    c18 = vcat(c[1:6], r_const, c[7:12])
    G18 = vcat(G[1:6, :], zeros(6, size(G, 2)), G[7:12, :])
    return dropzeros(Zonotope(c18, G18))
end

"Zonotope of the Taylor-model flowpipe `sol` at the single time `tp` (local time)."
function tm_point(sol, tp::Float64, r_const)
    for Rk in sol
        if tstart(Rk) - 1e-9 <= tp <= tend(Rk) + 1e-9
            tq = clamp(tp, tstart(Rk), tend(Rk))
            Z = set(overapproximate(Rk, Zonotope; Δt=RA.TimeInterval(tq, tq)))
            return embed18(Z, r_const)
        end
    end
    error("no Taylor-model reach set contains t = $tp")
end

"""
    saturated_phase!(acc, Z, t0, t1, tm_alg; T_chunk, max_gens)

Taylor-model flowpipe of the saturated field from the time-point zonotope `Z` at `t0`, kept up to the first
1 s step whose ||w|| lower bound is not above u_limit. Returns the time-point set and time reached.
"""
function saturated_phase!(acc::Acc, Z::Zonotope, t0::Float64, t1::Float64, tm_alg; T_chunk::Float64=100.0,
                          max_gens::Int=24)
    r_const = center(Z)[7:12]
    Z12 = dropzeros(Zonotope(center(Z)[idx_xe], genmat(Z)[idx_xe, :]))
    if ngens(Z12) > max_gens
        Z12 = reduce_order(Z12, max_gens ÷ 12)
    end
    p = ngens(Z12)
    npad = max(p, 12)
    Zpad = Zonotope(vcat(center(Z12), zeros(npad - 12)), vcat(genmat(Z12), zeros(npad - 12, p)))
    ivp = IVP(BlackBoxContinuousSystem(f_sat!, npad), Zpad)
    # cheap pre-check on the first step only, so that a chunk is not integrated when its first step fails
    sol1 = solve(ivp; tspan=(0.0, 1.0), alg=tm_alg)
    lb1 = minimum(w_bounds(C_dock, embed18(set(overapproximate(Rk, Zonotope)), r_const))[2] for Rk in sol1)
    lb1 <= u_limit && return Z, t0
    Tc = min(T_chunk, t1 - t0)
    nsteps = round(Int, Tc)
    sol = solve(ivp; tspan=(0.0, Tc), alg=tm_alg)
    step_sets = Vector{Vector{Zonotope}}()
    stop = nsteps
    for j in 0:(nsteps - 1)
        sets = Zonotope[]
        for Rk in sol
            a, b = tstart(Rk), tend(Rk)
            (b <= j + 1e-9 || a >= j + 1 - 1e-9) && continue
            Zj = set(overapproximate(Rk, Zonotope; Δt=RA.TimeInterval(max(a, Float64(j)), min(b, j + 1.0))))
            push!(sets, embed18(Zj, r_const))
        end
        lbj = minimum(w_bounds(C_dock, X)[2] for X in sets)
        if lbj <= u_limit
            stop = j
            break
        end
        push!(step_sets, sets)
    end
    for j in 0:(stop - 1), X in step_sets[j + 1]
        add_step!(acc, Int(t0) + j, X, C_dock, :saturated)
    end
    for k in 0:stop
        set_point!(acc, Int(t0) + k, tm_point(sol, Float64(k), r_const))
    end
    Zend = stop == 0 ? Z : tm_point(sol, Float64(stop), r_const)
    return Zend, t0 + stop
end

# ---------------------------------------------------------------- straddle regime (linear + disturbance)
"""
    straddle_step!(acc, Z, t0, approx; directional=true)

One 1 s step of z' = M_dock z + Bw d with d = sat(w) - w, from the time-point zonotope `Z` at `t0`. Over the
step's time-interval set Omega_0 (a zonotope with center c and generators g_j; w_c = C c, s = sum_j ||C g_j||):
d(z) = -alpha(z) what(z) with alpha(z) = max(0, ||w(z)|| - 25) in [0, rho], rho = ||w_c|| + s - 25, and
what(z) = w(z)/||w(z)||. With a fixed unit vector w0, ||what(z) - w0|| <= 2 s/(2 ||w_c|| - s) + ||what_c - w0||
=: eta (the first term is the sharp bound ||a/|a| - b/|b||| <= 2|a - b|/(|a| + |b|) with |a| >= ||w_c|| - s), so
d(z) lies in {-alpha w0 : alpha in [0, rho]} (+) Ball2(0, rho eta), which is enclosed by the zonotope with
center -(rho/2) w0 and generators (rho/2) w0, rho eta e_1, rho eta e_2, rho eta e_3. With `directional=false`
the plain enclosure Ball2(0, rho) (box of radius rho) is used. rho, eta and w0 are iterated to consistency with
Omega_0 (Forward discretization: Omega_0 = CH(Z, Phi Z (+) V (+) E+), time-point set Phi Z (+) V).
Returns the time-point set at t0 + 1 and rho.
"""
function straddle_step!(acc::Acc, Z::Zonotope, t0::Float64, approx; directional::Bool=true)
    C = C_dock
    wc = C * center(Z)
    s = sum(norm(C * view(genmat(Z), :, j)) for j in 1:ngens(Z))
    ρ = max(norm(wc) + s - u_limit, 0.0)
    w0 = wc / norm(wc)
    η = directional ? min(2s / max(2norm(wc) - s, 1e-12), 2.0) : 2.0
    Ω0 = Z
    Φ = Matrix(1.0I, 18, 18)
    V = Zonotope(zeros(18), zeros(18, 0))
    for it in 1:100
        ρe = max(ρ, 1e-12)
        if directional
            Ud = Zonotope(-(ρe / 2) * w0, hcat((ρe / 2) * w0, ρe * η * Matrix(1.0I, 3, 3)))
        else
            Ud = Zonotope(zeros(3), ρe * Matrix(1.0I, 3, 3))
        end
        U = Zonotope(Bw * center(Ud), Bw * genmat(Ud))
        sys = ConstrainedLinearControlContinuousSystem(M_dock, Matrix(1.0I, 18, 18), Universe(18), U)
        ivpd = discretize(RA._normalize(IVP(sys, Z)), 1.0, approx)
        Ω0 = initial_state(ivpd)
        Φ = state_matrix(ivpd)
        V = inputset(ivpd)
        wcΩ = C * center(Ω0)
        sΩ = sum(norm(C * view(genmat(Ω0), :, j)) for j in 1:ngens(Ω0))
        ρ_req = max(norm(wcΩ) + sΩ - u_limit, 0.0)
        if directional
            η_req = (2norm(wcΩ) > sΩ ? 2sΩ / (2norm(wcΩ) - sΩ) : 2.0) + norm(wcΩ / norm(wcΩ) - w0)
            η_req = min(η_req, 2.0)
        else
            η_req = 2.0
        end
        ok_ρ = ρ_req <= ρ * (1 + 1e-9) + 1e-12
        ok_η = !directional || η_req <= η * (1 + 1e-9) + 1e-12
        (ok_ρ && ok_η) && break
        ρ = max(ρ, ρ_req * 1.05 + 1e-9)
        η = directional ? min(max(η, η_req * 1.05 + 1e-9), 2.0) : 2.0
        w0 = wcΩ / norm(wcΩ)
        it == 100 && error("disturbance bound did not converge at t = $t0")
    end
    add_step!(acc, Int(t0), Ω0, C, :straddle)
    acc.rho[Int(t0) + 1] = ρ
    Znext = dropzeros(Zonotope(Φ * center(Z) + center(V), hcat(Φ * genmat(Z), genmat(V))))
    set_point!(acc, Int(t0) + 1, Znext)
    return Znext, ρ
end

# ---------------------------------------------------------------- segment drivers
function docking_segment!(acc::Acc, Z::Zonotope, t0::Float64, t1::Float64, make_alg, tm_alg, approx;
                          ignore_clamp::Bool=false, directional::Bool=true)
    if ignore_clamp
        Zend, _ = linear_phase!(acc, Z, t0, t1, :dock, make_alg; check_clamp=false)
        return Zend
    end
    t = t0
    while t < t1 - 1e-9
        u, l = w_bounds(C_dock, Z)
        if u <= u_limit
            Znew, tnew = linear_phase!(acc, Z, t, t1, :dock, make_alg; check_clamp=true)
        elseif l > u_limit
            Znew, tnew = saturated_phase!(acc, Z, t, t1, tm_alg)
        else
            Znew, tnew = Z, t
        end
        if tnew == t                      # no certified progress: one straddle step
            Znew, _ = straddle_step!(acc, Z, t, approx; directional=directional)
            tnew = t + 1
        end
        Z, t = Znew, tnew
    end
    return Z
end

"""
    verify(sched, make_alg, tm_alg, approx; ignore_clamp)

Runs the whole schedule. Returns the accumulator and the final time-point zonotope.
"""
function verify(sched::Schedule, make_alg, tm_alg, approx; ignore_clamp::Bool=false, directional::Bool=true)
    T = Int(round(sched.T))
    acc = Acc(T)
    Z = X0_zono
    for s in segments(sched)
        if s.mode === :nmt
            Z, treached = linear_phase!(acc, Z, s.t0, s.t1, :nmt, make_alg; check_clamp=!ignore_clamp)
            treached < s.t1 - 1e-9 && error("the ||w|| bound exceeds u_limit in NMT at t = $treached; not handled")
        else
            Z = docking_segment!(acc, Z, s.t0, s.t1, make_alg, tm_alg, approx; ignore_clamp=ignore_clamp,
                                 directional=directional)
        end
        if s.reset
            Z = reset_set(Z)
            set_point!(acc, Int(s.t1), Z)      # post-reset convention at reset times
        end
    end
    return acc, Z
end

# ---------------------------------------------------------------- metrics and output
function metrics(lo, hi)
    w = hi .- lo
    return vec(sum(w; dims=1)), vec(maximum(w; dims=1))
end

function phase_windows(phase)
    out = Any[]
    i = 1
    while i <= length(phase)
        j = i
        while j < length(phase) && phase[j + 1] == phase[i]
            j += 1
        end
        push!(out, Dict("phase" => string(phase[i]), "t_first" => i - 1, "t_last_step_start" => j - 1,
                        "steps" => j - i + 1))
        i = j + 1
    end
    return out
end

function write_hull_csv(path, lo, hi; interval::Bool)
    open(path, "w") do io
        print(io, interval ? "t,t_end" : "t")
        for nm in state_names
            print(io, ",", nm, "_lo,", nm, "_hi")
        end
        println(io)
        for k in 1:size(lo, 2)
            print(io, k - 1)
            interval && print(io, ",", k)
            for i in 1:18
                print(io, ",", @sprintf("%.12e", lo[i, k]), ",", @sprintf("%.12e", hi[i, k]))
            end
            println(io)
        end
    end
end

function write_diam_csv(path, acc::Acc, l1, linf)
    open(path, "w") do io
        println(io, "t,t_end,diam_L1_state18,width_inf_state18,u_bound,u_lower_bound,disturbance_radius,regime")
        for k in 1:length(l1)
            println(io, k - 1, ",", k, ",", @sprintf("%.12e", l1[k]), ",", @sprintf("%.12e", linf[k]), ",",
                    @sprintf("%.12e", acc.ub[k]), ",", @sprintf("%.12e", acc.lb[k]), ",",
                    @sprintf("%.6e", acc.rho[k]), ",", acc.phase[k])
        end
    end
end

"Replace NaN/Inf by null (not representable in JSON) recursively."
json_clean(x::AbstractFloat) = isfinite(x) ? x : nothing
json_clean(x::AbstractDict) = Dict{String,Any}(string(k) => json_clean(v) for (k, v) in x)
json_clean(x::AbstractVector) = Any[json_clean(v) for v in x]
json_clean(x::Symbol) = string(x)
json_clean(x) = x

function write_json(path, obj)
    obj = json_clean(obj)
    s = try
        JSON.json(obj; pretty=true)
    catch
        JSON.json(obj, 2)
    end
    write(path, s)
end

function cpu_model()
    try
        for l in split(read(`lscpu`, String), "\n")
            occursin("Model name", l) && return strip(split(l, ":"; limit=2)[2])
        end
    catch
    end
    return "unknown"
end

"""
Containment of simulation traces (sim_k.csv in the given directories) in the per-step hulls. A row counts as
outside when it exceeds the hull by more than `tol` (km or km/s); the simulations run at rtol 1e-9 on values of
up to 85 km, and the extreme initial errors sit on the boundary of the exact reach set, so excesses of order
1e-8 are the integrators' own error. The maximum excess is reported in any case.
"""
function check_simulations(dirs, lo, hi; tol=1e-6)
    out = Any[]
    for d in dirs, k in 1:5
        path = joinpath(d, "sim_$(k).csv")
        isfile(path) || continue
        lines = filter(l -> !isempty(strip(l)), readlines(path))
        header = strip.(split(lines[1], ","))
        col = Dict(h => i for (i, h) in enumerate(header))
        cols = [col[nm] for nm in state_names]
        nviol = 0
        first_viol = nothing
        worst = 0.0
        nrows = 0
        for l in lines[2:end]
            f = split(l, ",")
            t = round(Int, parse(Float64, f[col["t"]]))
            j = min(t, size(lo, 2) - 1) + 1          # step [t, t+1] (t = T uses the last step)
            z = [parse(Float64, f[c]) for c in cols]
            viol = max(maximum(lo[:, j] .- z), maximum(z .- hi[:, j]))
            nrows += 1
            worst = max(worst, viol)
            if viol > tol
                nviol += 1
                first_viol === nothing && (first_viol = t)
            end
        end
        push!(out, Dict("file" => path, "rows" => nrows, "rows_outside_hull_by_more_than_tol" => nviol, "tol" => tol,
                        "first_violation_t" => first_viol, "max_excess" => worst))
        @printf("%s: %d/%d rows outside the per-step hull by more than %.0e (first at t=%s); max excess %.3e\n", path,
                nviol, nrows, tol, first_viol, worst)
    end
    return out
end

# ---------------------------------------------------------------- main
function parse_args(args)
    opts = Dict{String,String}("out" => @__DIR__)
    i = 1
    while i <= length(args)
        if args[i] in ("--out", "--transitions", "--verse") && i < length(args)
            opts[args[i][3:end]] = args[i + 1]
            i += 2
        else
            error("unknown argument $(args[i])")
        end
    end
    return opts
end

function load_schedule(opts)
    haskey(opts, "transitions") ||
        return nominal_schedule, "Verse ground updates (verse/transitions.json): switch 1800, resets 900/1800/2700"
    d = JSON.parsefile(opts["transitions"])
    s = Schedule(Float64(d["switch_time"]), Float64.(d["reset_times"]), nominal_schedule.T)
    return s, "from $(opts["transitions"]): switch $(s.t_switch), resets $(s.t_resets)"
end

function summarize(name, acc::Acc, t_first, t_second; extra=Dict{String,Any}())
    l1, linf = metrics(acc.lo, acc.hi)
    ubmax, kmax = findmax(acc.ub)
    exceed = findall(>(u_limit), acc.ub)
    pl1, _ = metrics(acc.plo, acc.phi)
    r = Dict{String,Any}("name" => name, "runtime_s_first_call" => t_first, "runtime_s_second_call" => t_second,
                         "diam_final" => l1[end], "diam_mean" => mean(l1), "F_over_I" => l1[end] / diam_0,
                         "A_over_I" => mean(l1) / diam_0, "width_inf_final" => linf[end],
                         "width_inf_max" => maximum(linf), "diam_step0" => l1[1],
                         "timepoint_diam_final" => pl1[end], "timepoint_F_over_I" => pl1[end] / diam_0,
                         "u_bound_max" => ubmax, "u_bound_argmax_t" => kmax - 1,
                         "u_bound_steps_above_limit" => length(exceed),
                         "u_bound_above_limit_window" => isempty(exceed) ? nothing : [exceed[1] - 1, exceed[end]],
                         "regimes" => phase_windows(acc.phase),
                         "steps_saturated" => count(==(:saturated), acc.phase),
                         "steps_straddle" => count(==(:straddle), acc.phase),
                         "disturbance_radius_max" => maximum(acc.rho))
    merge!(r, extra)
    @printf("runtime: first call %.3f s (includes compilation), second call %.3f s\n", t_first, t_second)
    @printf("F/I = %.5f, A/I = %.5f (final L1 %.5f, mean %.5f, step 0 %.5f, initial %.1f); inf-width final %.5f\n",
            r["F_over_I"], r["A_over_I"], l1[end], mean(l1), l1[1], diam_0, linf[end])
    @printf("max ||w||_2 upper bound %.4f at t = %d; above 25 on %d steps %s\n", ubmax, kmax - 1, length(exceed),
            string(r["u_bound_above_limit_window"]))
    println("regimes: ", join(["$(w["phase"]) [$(w["t_first"]), $(w["t_last_step_start"] + 1)]" for w in r["regimes"]], ", "))
    return r
end

function main(args)
    opts = parse_args(args)
    outdir = opts["out"]
    mkpath(outdir)
    sched, sched_desc = load_schedule(opts)
    T = Int(round(sched.T))
    print_gain()
    println("schedule: ", sched_desc)
    for s in segments(sched)
        println("  ", s)
    end

    approx = Forward(; setops=:zono)
    glgm(δ) = () -> GLGM06(; δ=δ, approx_model=Forward(; setops=:zono), max_order=20)
    tm_default = TMJets21a(; orderQ=2, orderT=8, abstol=1e-12)
    settings = [
        ("sound: GLGM06 δ=1 Forward(:zono) max_order=20 (linear) + TMJets21a(orderQ=2, orderT=8, abstol=1e-12) (saturated) + 1 s disturbance steps (straddle)",
         glgm(1.0), tm_default, false, true),
        ("sound: GLGM06 δ=0.1 Forward(:zono) max_order=20 + TMJets21a(orderQ=2, orderT=8, abstol=1e-12)",
         glgm(0.1), tm_default, false, true),
        ("sound: BOX δ=1 Forward (non-recursive) + TMJets21a(orderQ=2, orderT=8, abstol=1e-12)",
         () -> BOX(; δ=1.0), tm_default, false, true),
        ("sound: GLGM06 δ=1 Forward(:zono) + TMJets21a(orderQ=2, orderT=6, abstol=1e-10)",
         glgm(1.0), TMJets21a(; orderQ=2, orderT=6, abstol=1e-10), false, true),
        ("sound: GLGM06 δ=1 Forward(:zono) + TMJets21a default, straddle with the plain ball ||d|| <= rho (no direction)",
         glgm(1.0), tm_default, false, false),
        ("UNSOUND reference: linear closed loop everywhere, clamp ignored (GLGM06 δ=1 Forward(:zono))",
         glgm(1.0), tm_default, true, true),
    ]
    primary = 1

    results = Any[]
    primary_acc = nothing
    for (i, (name, make_alg, tm_alg, ignore, directional)) in enumerate(settings)
        println("\n=== ", name)
        local acc
        try
            t1 = @elapsed (acc, _) = verify(sched, make_alg, tm_alg, approx; ignore_clamp=ignore, directional=directional)
            t2 = @elapsed (acc, _) = verify(sched, make_alg, tm_alg, approx; ignore_clamp=ignore, directional=directional)
            r = summarize(name, acc, t1, t2; extra=Dict{String,Any}("sound" => !ignore))
            push!(results, r)
        catch err
            msg = sprint(showerror, err)
            println("FAILED: ", msg)
            push!(results, Dict{String,Any}("name" => name, "failed" => msg, "sound" => !ignore))
            continue
        end
        i == primary && (primary_acc = acc)
    end

    # package-default approximation model of GLGM06, for the record (linear phases only)
    println("\n=== note: GLGM06 δ=1 with the package-default FirstOrderZonotope model, clamp ignored")
    tfo = @elapsed (acc_fo, _) = verify(sched, () -> GLGM06(; δ=1.0, max_order=20), tm_default, approx; ignore_clamp=true)
    r_fo = summarize("GLGM06 δ=1 FirstOrderZonotope (package default), clamp ignored (single call)", acc_fo, tfo, NaN;
                     extra=Dict{String,Any}("sound" => false))
    push!(results, r_fo)

    acc = primary_acc
    l1, linf = metrics(acc.lo, acc.hi)
    write_hull_csv(joinpath(outdir, "reach_hull.csv"), acc.lo, acc.hi; interval=true)
    write_hull_csv(joinpath(outdir, "reach_points.csv"), acc.plo, acc.phi; interval=false)
    write_diam_csv(joinpath(outdir, "diam.csv"), acc, l1, linf)

    sim_dirs = [outdir]
    haskey(opts, "verse") && push!(sim_dirs, opts["verse"])
    println()
    sims = check_simulations(sim_dirs, acc.lo, acc.hi)

    pr = results[primary]
    result = Dict{String,Any}(
        "tool" => "JuliaReach (ReachabilityAnalysis.jl)",
        "versions" => Dict("julia" => string(VERSION),
                           "ReachabilityAnalysis" => string(pkgversion(ReachabilityAnalysis)),
                           "LazySets" => string(pkgversion(LazySets)),
                           "MatrixEquations" => string(pkgversion(MatrixEquations))),
        "hostname" => gethostname(), "cpu" => cpu_model(), "threads" => Threads.nthreads(),
        "horizon_s" => T, "time_step_s" => 1,
        "schedule" => Dict("description" => sched_desc, "t_switch" => sched.t_switch, "t_resets" => sched.t_resets,
                           "segments" => [string(s) for s in segments(sched)]),
        "method" => Dict(
            "structure" => "sequential over the time-triggered segments; exact time-point set at a segment end; reset e := fresh box as P Z (+) W on zonotopes",
            "linear_regime" => "linear closed loop z' = M z (clamp inactive), ReachabilityAnalysis.solve with the algorithm named in primary_setting; certified per 1 s step by the upper bound of ||w||_2 <= 25 over the time-interval reach set",
            "saturated_regime" => "u = 25 w/||w||_2 on the 12-dimensional (x, e) subsystem (r constant in Docking), TMJets21a Taylor models from the time-point zonotope (one Taylor variable per generator, state padded with constant variables when the zonotope has more generators than dimensions); per-step hulls by evaluating the Taylor models on [t, t+1]; kept up to the first step whose lower bound of ||w||_2 is not above 25",
            "straddle_regime" => "z' = M_dock z + Bw d with d = sat(w) - w = -alpha what, alpha in [0, rho], rho = ub - 25 (ub the upper bound of ||w||_2 over the step's time-interval set); with a fixed unit vector w0, ||what - w0|| <= eta = 2 s/(2||w_c|| - s) + ||what_c - w0|| (s the generator spread of w, w_c its center), so d lies in the segment {-alpha w0} plus the ball of radius rho eta, enclosed by a zonotope; one 1 s step at a time with the Forward discretization (Frehse et al. 2011): time-interval set CH(Z, Phi Z (+) V (+) E+), time-point set Phi Z (+) V; rho, eta, w0 iterated to consistency",
            "w_bounds" => "zonotope (c, G): ||C c||_2 + sum_j ||C g_j||_2 (upper), ||C c||_2 - sum_j ||C g_j||_2 (lower), C = [-g, g, -g] in NMT and [-g, 0, -g] in Docking"),
        "primary_setting" => settings[primary][1],
        "runtime_s_first_call" => pr["runtime_s_first_call"],
        "runtime_s_second_call" => pr["runtime_s_second_call"],
        "runtime_note" => "@elapsed around verify(...) only (all segments and regimes, no file output); the first call includes compilation",
        "diam_0" => diam_0, "diam_final" => pr["diam_final"], "diam_mean" => pr["diam_mean"],
        "F_I" => pr["F_over_I"], "A_I" => pr["A_over_I"],
        "F_I_state18" => pr["F_over_I"], "A_I_state18" => pr["A_over_I"],
        "diam_final_state18" => pr["diam_final"], "diam_mean_state18" => pr["diam_mean"],
        "width_inf_final_state18" => pr["width_inf_final"], "width_inf_max_state18" => pr["width_inf_max"],
        "diam_step0_state18" => pr["diam_step0"],
        "timepoint_diam_final" => pr["timepoint_diam_final"], "timepoint_F_I" => pr["timepoint_F_over_I"],
        "u_limit" => u_limit,
        "u_bound_max" => pr["u_bound_max"], "u_bound_argmax_t" => pr["u_bound_argmax_t"],
        "u_bound_steps_above_limit" => pr["u_bound_steps_above_limit"],
        "u_bound_above_limit_window" => pr["u_bound_above_limit_window"],
        "u_bound_max_before_docking" => maximum(acc.ub[1:Int(sched.t_switch)]),
        "regimes" => pr["regimes"],
        "disturbance_radius_max" => pr["disturbance_radius_max"],
        "g" => [g[i, :] for i in 1:3], "care_residual" => care_residual,
        "settings_tried" => results,
        "simulation_containment" => sims,
        "metric" => "per 1 s step [t, t+1], t = 0..3599 (3600 steps, as Verse's time_step_diameter_rect): box hull of the time-interval reach sets of the step over the 18 state coordinates (clocks excluded; the model has one node alive at any time), L1 diameter = sum of the 18 widths; F/I = last step / 15, A/I = mean over the steps / 15; infinity-norm width = max coordinate width. reach_points.csv holds the time-point sets at t = 0..3600 (post-reset at reset times).",
        "deviations" => String[
            "The 2-norm clamp is active on the Docking phase (||w|| about 58 at t = 1800); it is handled soundly by the three-regime scheme above (saturated: TMJets; straddle: linear + bounded disturbance; linear otherwise). The regime windows are in `regimes`; diam.csv has the per-step ||w|| bounds and the regime.",
            "The schedule is the one Verse executed (transitions.json): error resets in force at t = 900, 1800, 2700 and the switch to Docking at 1800. The Julia reset is applied to the exact time-point set at those times; Verse applies it to its segment rectangle over [t, t+1].",
            "The metric is over the 18 state coordinates only (the clocks are deterministic and not part of the state here); Verse's demo value includes the two clock widths.",
            "GLGM06 with its default FirstOrderZonotope approximation model bloats Omega_0 by (e^{||M||δ} - 1 - ||M||δ)·||X0||_inf, about 60 km at δ = 1 for this model (||X0||_inf = 85), so the Forward model (Frehse et al. 2011, as used by BOX/LGG09) is used for the linear regime; the default's result is listed in settings_tried for the record.",
        ])
    write_json(joinpath(outdir, "result.json"), result)
    println("\nwrote reach_hull.csv, reach_points.csv, diam.csv, result.json to $outdir")
end

if abspath(PROGRAM_FILE) == @__FILE__
    main(ARGS)
end
