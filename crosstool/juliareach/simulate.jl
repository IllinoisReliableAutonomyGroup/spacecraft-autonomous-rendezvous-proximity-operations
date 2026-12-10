# simulate.jl -- nonlinear closed-loop simulation (with the 2-norm clamp of u) of the simplified docking
# benchmark, mirroring OrbitalAgent.TC_simulate (Radau, rtol 1e-9, atol 1e-12) and the Verse discrete logic.
#
# Usage:
#   julia --project=. simulate.jl [--verse DIR_OR_FILE] [--out DIR]
#
# Without --verse: the five initial errors of ../README.md are run, the error is reset to 0 at the reset times Verse
# uses (900, 1800, 2700), the mode switches to Docking at 1800, and sim_k.csv (k = 1..5) is written to DIR.
# With --verse: for each k, the Verse trace DIR/sim_k.csv (or the given file, k = 1) is read; the error values
# right after each reset (detected as jumps in the error columns) are applied at exactly those times, the
# Docking switch time is detected from the reference columns becoming constant, and the maximum absolute
# difference per coordinate against the Verse trace is reported (also in sim_summary.json).

include(joinpath(@__DIR__, "model.jl"))
using OrdinaryDiffEq
using OrdinaryDiffEqFIRK: RadauIIA5
using JSON

const initial_errors = [[2.5, 2.5, 2.5], [-2.5, -2.5, -2.5], [2.5, -2.5, 0.0], [0.0, 0.0, 0.0], [-1.25, 2.5, -0.5]]
const csv_header = "t,x,y,z,vx,vy,vz,rx,ry,rz,rvx,rvy,rvz,ex,ey,ez,evx,evy,evz"

# ---------------------------------------------------------------- dynamics
mutable struct Params
    docking::Bool
end

"u before the clamp: g (target - (x + e))."
function u_linear(z::AbstractVector, docking::Bool)
    u = zeros(eltype(z), 3)
    @inbounds for i in 1:3
        s = 0.0
        for j in 1:6
            tgt = docking ? 0.0 : z[6 + j]
            s += g[i, j] * (tgt - z[j] - z[12 + j])
        end
        u[i] = s
    end
    return u
end

function closed_loop!(dz, z, p::Params, t)
    x = view(z, 1:6)
    r = view(z, 7:12)
    e = view(z, 13:18)
    u = u_linear(z, p.docking)   # eltype-generic so that RadauIIA5's ForwardDiff Jacobian works
    un = norm(u)
    if un > u_limit
        u .*= u_limit / un
    end
    dz[1:6] .= A * x .+ B * u
    if p.docking
        dz[7:12] .= 0.0
    else
        dz[7:12] .= A * r
    end
    dz[13:18] .= A * e
    return nothing
end

# ---------------------------------------------------------------- one simulation
"""
    simulate(e0_pos; t_switch, resets, T, dt_fine)

`resets` is a vector of (time, e_new) pairs applied in order (e := e_new at that time). Returns the
18-state trace at integer times (18 x (T+1); at an event time the row holds the post-event state), plus
clamp statistics computed on a grid of spacing `dt_fine`.
"""
function simulate(e0_pos::AbstractVector; t_switch::Float64=nominal_schedule.t_switch,
                  resets=[(t, zeros(6)) for t in nominal_schedule.t_resets],
                  T::Float64=nominal_schedule.T, dt_fine::Float64=0.1)
    z = vcat(x0, r0, Vector{Float64}(e0_pos), zeros(3))
    nint = Int(round(T)) + 1
    Zint = fill(NaN, 18, nint)
    Zint[:, 1] .= z
    events = sort(vcat([(t, :reset, e) for (t, e) in resets], [(t_switch, :switch, Float64[])]); by=first)
    events = [ev for ev in events if 0 < ev[1] <= T]
    bounds = vcat(0.0, [ev[1] for ev in events], T)
    t_cur = 0.0
    docking = false
    umax_lin = 0.0
    clamp_time = 0.0            # total time (on the fine grid) with ||u_lin|| > u_limit
    clamp_windows = Tuple{Float64,Float64}[]
    open_window = nothing
    for (i, ev) in enumerate(vcat(events, [(T, :end, Float64[])]))
        t_ev = ev[1]
        if t_ev > t_cur
            nfine = Int(round((t_ev - t_cur) / dt_fine))
            saveat = range(t_cur, t_ev; length=nfine + 1)
            prob = ODEProblem(closed_loop!, z, (t_cur, t_ev), Params(docking))
            sol = solve(prob, RadauIIA5(); reltol=1e-9, abstol=1e-12, saveat=saveat, dense=false)
            for (tt, zz) in zip(sol.t, sol.u)
                un = norm(u_linear(zz, docking))
                umax_lin = max(umax_lin, un)
                if un > u_limit
                    clamp_time += dt_fine
                    open_window === nothing && (open_window = tt)
                elseif open_window !== nothing
                    push!(clamp_windows, (open_window, tt))
                    open_window = nothing
                end
                k = round(Int, tt)
                if abs(tt - k) < 1e-6 && 0 <= k < nint
                    Zint[:, k + 1] .= zz
                end
            end
            z = copy(sol.u[end])
            t_cur = t_ev
        end
        if ev[2] === :reset
            z = reset_point(z, ev[3])
        elseif ev[2] === :switch
            docking = true
        end
        k = round(Int, t_cur)
        if abs(t_cur - k) < 1e-6 && 0 <= k < nint
            Zint[:, k + 1] .= z   # post-event state at the event time
        end
    end
    open_window !== nothing && push!(clamp_windows, (open_window, T))
    return (Z=Zint, umax_lin=umax_lin, clamp_time=clamp_time, clamp_windows=clamp_windows)
end

# ---------------------------------------------------------------- CSV I/O
function write_trace(path::AbstractString, Z::AbstractMatrix)
    open(path, "w") do io
        println(io, csv_header)
        for k in 1:size(Z, 2)
            print(io, k - 1)
            for i in 1:18
                print(io, ",", @sprintf("%.12e", Z[i, k]))
            end
            println(io)
        end
    end
end

"Read a Verse-style CSV (header with t and the 18 state names, possibly extra columns, duplicate times allowed)."
function read_trace(path::AbstractString)
    lines = filter(l -> !isempty(strip(l)), readlines(path))
    header = strip.(split(lines[1], ","))
    col = Dict(h => i for (i, h) in enumerate(header))
    tcol = col["t"]
    cols = [col[nm] for nm in state_names]
    ts = Float64[]
    rows = Vector{Vector{Float64}}()
    for l in lines[2:end]
        f = split(l, ",")
        push!(ts, parse(Float64, f[tcol]))
        push!(rows, [parse(Float64, f[c]) for c in cols])
    end
    return ts, rows
end

"Detect error resets (jumps in the position-error columns) and the Docking switch (reference frozen)."
function detect_events(ts, rows; jump_tol=0.2)
    resets = Tuple{Float64,Vector{Float64}}[]
    for i in 2:length(rows)
        if maximum(abs.(rows[i][13:15] .- rows[i - 1][13:15])) > jump_tol
            push!(resets, (ts[i], rows[i][13:18]))
        end
    end
    t_switch = NaN
    for i in 2:length(rows)
        if ts[i] > ts[i - 1] && maximum(abs.(rows[i][7:12] .- rows[i - 1][7:12])) < 1e-12
            t_switch = ts[i - 1]
            break
        end
    end
    return resets, t_switch
end

"Last row per integer time (post-reset row when times are duplicated)."
function rows_at_integer_times(ts, rows, T)
    nint = Int(round(T)) + 1
    Z = fill(NaN, 18, nint)
    for (t, r) in zip(ts, rows)
        k = round(Int, t)
        if abs(t - k) < 1e-6 && 0 <= k < nint
            Z[:, k + 1] .= r
        end
    end
    return Z
end

# ---------------------------------------------------------------- main
function parse_args(args)
    opts = Dict{String,String}("out" => @__DIR__)
    i = 1
    while i <= length(args)
        if args[i] in ("--verse", "--out") && i < length(args)
            opts[args[i][3:end]] = args[i + 1]
            i += 2
        else
            error("unknown argument $(args[i])")
        end
    end
    return opts
end

function main(args)
    opts = parse_args(args)
    outdir = opts["out"]
    mkpath(outdir)
    verse = get(opts, "verse", nothing)
    summary = Dict{String,Any}("tool" => "Julia OrdinaryDiffEq RadauIIA5, reltol 1e-9, abstol 1e-12",
                               "julia" => string(VERSION), "runs" => Any[])
    print_gain()
    for (k, e0) in enumerate(initial_errors)
        run = Dict{String,Any}("k" => k, "e0" => e0)
        resets = [(t, zeros(6)) for t in nominal_schedule.t_resets]
        t_switch = nominal_schedule.t_switch
        verse_Z = nothing
        if verse !== nothing
            vpath = isdir(verse) ? joinpath(verse, "sim_$(k).csv") : verse
            if isfile(vpath)
                ts, rows = read_trace(vpath)
                det_resets, det_switch = detect_events(ts, rows)
                if isempty(det_resets)
                    @warn "no error resets detected in $vpath; resetting to 0 at the nominal times"
                else
                    resets = det_resets
                end
                if !isnan(det_switch)
                    t_switch = det_switch
                else
                    @warn "no Docking switch detected in $vpath; using t_switch = $t_switch"
                end
                verse_Z = rows_at_integer_times(ts, rows, nominal_schedule.T)
                run["verse_file"] = vpath
                run["verse_reset_times"] = [t for (t, _) in resets]
                run["verse_reset_values"] = [e for (_, e) in resets]
                run["verse_t_switch"] = t_switch
                println("k=$k: Verse resets at ", [t for (t, _) in resets], ", switch at ", t_switch)
            else
                @warn "Verse trace $vpath not found; running with resets to 0"
            end
        end
        res = simulate(e0; t_switch=t_switch, resets=resets)
        write_trace(joinpath(outdir, "sim_$(k).csv"), res.Z)
        run["max_u_linear_norm"] = res.umax_lin
        run["clamp_active_time_s"] = res.clamp_time
        run["clamp_windows"] = [[a, b] for (a, b) in res.clamp_windows]
        @printf("k=%d: max ||u_lin||_2 = %.4f, clamp active for %.1f s, windows %s\n", k, res.umax_lin,
                res.clamp_time, res.clamp_windows)
        if verse_Z !== nothing
            d = [maximum(filter(!isnan, abs.(res.Z[i, :] .- verse_Z[i, :]))) for i in 1:18]
            run["max_abs_diff_vs_verse"] = Dict(state_names[i] => d[i] for i in 1:18)
            run["max_abs_diff_vs_verse_overall"] = maximum(d)
            println("k=$k: max |Julia - Verse| per coordinate:")
            for i in 1:18
                @printf("    %-4s %.3e\n", state_names[i], d[i])
            end
        end
        push!(summary["runs"], run)
    end
    summary["max_u_linear_norm_over_runs"] = maximum(r["max_u_linear_norm"] for r in summary["runs"])
    summary["g"] = [g[i, :] for i in 1:3]
    open(joinpath(outdir, "sim_summary.json"), "w") do io
        s = try
            JSON.json(summary; pretty=true)
        catch
            JSON.json(summary, 2)
        end
        write(io, s)
    end
    println("wrote sim_1..5.csv and sim_summary.json to $outdir")
end

if abspath(PROGRAM_FILE) == @__FILE__
    main(ARGS)
end
