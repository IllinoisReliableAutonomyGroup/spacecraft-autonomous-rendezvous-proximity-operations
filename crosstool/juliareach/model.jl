# model.jl -- simplified spacecraft docking benchmark (cross-tool baseline), shared definitions.
#
# Source of truth: the Verse scripts orbital_docking_{demo_ver,agent,controller,sensor}_simple_same_real.py
# (Verse-library tag tacas27-sensor-programs). See ../README.md in the crosstool directory.
#
# State z = [x; r; e] in R^18 (the two clocks timer, time are deterministic and handled by the schedule):
#   x = (x, y, z, vx, vy, vz)        true relative state of the deputy in the chief's LVLH frame (km, km/s)
#   r = (rx, ry, rz, rvx, rvy, rvz)  reference state the deputy tracks
#   e = (ex, ey, ez, evx, evy, evz)  estimation error, estimate = x + e
#
# Flow: u = g (target - (x + e)), clamped to ||u||_2 <= u_limit; dx/dt = A x + B u; de/dt = A e;
#   NMT:     target = r, dr/dt = A r
#   Docking: target = 0, dr/dt = 0
#
# Running this file directly prints the LQR gain g.

using LinearAlgebra
using Printf
using MatrixEquations
using LazySets

# ---------------------------------------------------------------- constants
const n_mm = 0.0012          # mean motion (rad/s)
const m_sat = 10000.0        # mass (kg)
const u_limit = 25.0         # 2-norm clamp on u

const A = let n = n_mm
    [0.0    0.0  0.0    1.0  0.0  0.0;
     0.0    0.0  0.0    0.0  1.0  0.0;
     0.0    0.0  0.0    0.0  0.0  1.0;
     3n^2   0.0  0.0    0.0  2n   0.0;
     0.0    0.0  0.0   -2n   0.0  0.0;
     0.0    0.0 -n^2    0.0  0.0  0.0]
end
const B = [zeros(3, 3); Matrix(1.0I, 3, 3) / m_sat]
const Q = Matrix(Diagonal([100.0, 100.0, 100.0, 1.0, 1.0, 1.0]))
const R = 100.0 * Matrix(1.0I, 3, 3)

# LQR gain: S solves A'S + SA - SBR^{-1}B'S + Q = 0, g = R^{-1} B' S (3x6).
# MatrixEquations.arec(A, B, R, Q) returns (S, eigenvalues of A-BF, F = R^{-1}B'S, ...).
const S_care = arec(A, B, R, Q)[1]
const g = R \ (B' * S_care)
const care_residual = norm(A' * S_care + S_care * A - S_care * B * (R \ (B' * S_care)) + Q)

# ---------------------------------------------------------------- closed loop (linear, clamp inactive)
const Z6 = zeros(6, 6)
const Z36 = zeros(3, 6)
const M_nmt = [A - B * g   B * g   -B * g;
               Z6          A       Z6;
               Z6          Z6      A]
const M_dock = [A - B * g  Z6      -B * g;
                Z6         Z6      Z6;
                Z6         Z6      A]
# u = C z (before the clamp)
const C_nmt = [-g  g  -g]
const C_dock = [-g  Z36  -g]

closed_loop_matrix(mode::Symbol) = mode === :nmt ? M_nmt : M_dock
control_matrix(mode::Symbol) = mode === :nmt ? C_nmt : C_dock

# ---------------------------------------------------------------- initial set (mode NMT, timer = time = 0)
const ry0 = 75.0
const x0 = [0.0, ry0 + 10.0, 0.0, n_mm / 2 * ry0 * 0.9, 0.0, 0.0]   # (0, 85, 0, 0.0405, 0, 0)
const r0 = [0.0, ry0, 0.0, n_mm / 2 * ry0, 0.0, 0.0]                # (0, 75, 0, 0.045, 0, 0)
const e0_radius = [2.5, 2.5, 2.5, 0.0, 0.0, 0.0]

const z0_center = vcat(x0, r0, zeros(6))
const z0_radius = vcat(zeros(12), e0_radius)
const X0_box = Hyperrectangle(z0_center, z0_radius)
const diam_0 = sum(2 .* z0_radius)   # 15

"Zonotope with one generator per coordinate of nonzero radius."
function box_to_zonotope(c::AbstractVector, r::AbstractVector)
    idx = findall(!iszero, r)
    G = zeros(length(c), length(idx))
    for (j, i) in enumerate(idx)
        G[i, j] = r[i]
    end
    return Zonotope(Vector{Float64}(c), G)
end
const X0_zono = box_to_zonotope(z0_center, z0_radius)

# ---------------------------------------------------------------- reset (sensor, go_mode Active): e := fresh box
const eps_pos = 0.5
const eps_vel = 1.0e-5
const reset_radius = vcat(zeros(12), fill(eps_pos, 3), fill(eps_vel, 3))
const P_reset = Matrix(Diagonal(vcat(ones(12), zeros(6))))          # keeps x, r; zeroes e
const W_reset = Hyperrectangle(zeros(18), reset_radius)             # fresh error box
const G_reset = box_to_zonotope(zeros(18), reset_radius).generators  # 18x6

"Reset of a zonotope: e := fresh box, i.e. Z -> P Z + W."
function reset_set(Z::Zonotope)
    Gp = P_reset * genmat(Z)
    keep = [!iszero(view(Gp, :, j)) for j in 1:size(Gp, 2)]
    return Zonotope(P_reset * center(Z), hcat(Gp[:, keep], G_reset))
end

"Reset of a point: e := value (default 0)."
function reset_point(z::AbstractVector, e_new::AbstractVector=zeros(6))
    w = copy(z)
    w[13:18] .= e_new
    return w
end

# ---------------------------------------------------------------- discrete schedule (time-triggered)
# Verse checks guards once per 1 s segment. timer >= 900 fires on the segment [900, 901] (go_mode := Active,
# timer := 0; at 1800 also NMT -> Docking since time >= 1780); the Active node and its Passive child both start
# at t = 900, so the error reset is in force from t = 900 on (verse/transitions.json). Same at 1800 and 2700.
struct Schedule
    t_switch::Float64            # NMT -> Docking (dynamics change, no reset of z)
    t_resets::Vector{Float64}    # error resets
    T::Float64                   # horizon
end
const nominal_schedule = Schedule(1800.0, [900.0, 1800.0, 2700.0], 3600.0)

"Segments (t0, t1, mode, reset_at_end) covering [0, T]."
function segments(s::Schedule)
    events = sort(unique(vcat(s.t_switch, s.t_resets)))
    events = filter(t -> 0 < t < s.T, events)
    bounds = vcat(0.0, events, s.T)
    out = NamedTuple{(:t0, :t1, :mode, :reset),Tuple{Float64,Float64,Symbol,Bool}}[]
    for i in 1:(length(bounds) - 1)
        t0, t1 = bounds[i], bounds[i + 1]
        mode = t0 < s.t_switch ? :nmt : :dock
        push!(out, (t0=t0, t1=t1, mode=mode, reset=(t1 in s.t_resets)))
    end
    return out
end

const state_names = ["x", "y", "z", "vx", "vy", "vz",
                     "rx", "ry", "rz", "rvx", "rvy", "rvz",
                     "ex", "ey", "ez", "evx", "evy", "evz"]

# ---------------------------------------------------------------- reporting
function print_gain(io::IO=stdout)
    println(io, "g = R^{-1} B' S  (3x6), CARE residual ", @sprintf("%.3e", care_residual))
    for i in 1:3
        println(io, join([@sprintf("%.12e", g[i, j]) for j in 1:6], "  "))
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    print_gain()
    println("eigenvalues of A - B g: ", eigvals(A - B * g))
    println("initial L1 diameter: ", diam_0)
    println("segments (nominal schedule): ")
    for s in segments(nominal_schedule)
        println("  ", s)
    end
end
