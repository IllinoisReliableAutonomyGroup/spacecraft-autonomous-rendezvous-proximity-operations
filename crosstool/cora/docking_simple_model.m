function M = docking_simple_model()
% docking_simple_model - constants, closed-loop dynamics, initial set, reset
%    sets and event schedule of the simplified spacecraft docking benchmark
%    (MODEL.md with the Verse reference data of ../verse/transitions.json),
%    in the form docking_simple_verify.m and docking_simple_sim.m consume.
%
% Syntax:
%    M = docking_simple_model()
%
% Outputs (fields of M):
%    n, m, u_limit           - mean motion [rad/s], mass [kg], 2-norm clamp on u
%    A, B, Q, R, S, g        - CW matrices, LQR weights, CARE solution S and
%                              gain g = R^{-1} B' S (3x6)
%    g_source, care_residual - which CARE solver produced S, and
%                              ||A'S + SA - SBR^{-1}B'S + Q||_F
%    nx, nz                  - 18 physical states, 20 states incl. the clocks
%    A_nmt, A_dock           - 20x20 matrices of the unclamped linear closed
%                              loop (mode NMT, Docking) over
%                              z = [x; r; e; timer; time]
%    c_clock                 - affine term: dtimer/dt = dtime/dt = 1
%    Gw_nmt, Gw_dock         - 3x20 maps with w = Gw * z, the control before
%                              the clamp (u = w if ||w|| <= u_limit, else
%                              u = u_limit w/||w||)
%    f_sat, f_blend          - function handles (x,u) of the Docking dynamics
%                              with the clamp active (u = u_limit w/||w||) and
%                              with u = u(1) * w, u(1) in [kappa_lo, 1], the
%                              model of the steps on which the clamp is active
%                              on part of the set only
%    has_cora                - CORA found on the path
%    sys_nmt, sys_dock       - CORA linearSys objects x' = A_mode x + c_clock
%    sys_sat, sys_blend      - CORA nonlinearSys objects of f_sat, f_blend
%    x0, r0                  - initial true and reference state (points)
%    z0_center, R0_generators- center and generators of the initial set
%    R0, R0_interval         - initial set as CORA zonotope / interval (20-dim,
%                              generators only in ex, ey, ez: radius 2.5)
%    reset_rad               - radii of the fresh error box [0.5 0.5 0.5 1e-5 1e-5 1e-5]
%    reset_generators        - 20x6 generators of the fresh error box
%    reset_box, reset_box_z  - the box as CORA interval (6-dim) and lifted to
%                              20 dims as a zonotope centered at 0
%    M_zero_e, M_zero_timer  - 20x20 linear maps zeroing the e block / the timer
%    T, dt, events, segments - horizon, step, the discrete schedule
%    e0_sim                  - 5x3 initial position errors of the simulations
%
% Schedule (Verse reference data): the ground update is in force at
% t = 900, 1800 and 2700 exactly: timer := 0 and the error is reset (in
% verification to the box, in simulation to the values of sim_resets.json);
% at 1800 the mode switches from NMT to Docking. Horizon 3600, step 1.
%
% The CARE is solved with icare (Control System Toolbox) when available,
% otherwise with care, otherwise with an ordered real Schur decomposition of
% the Hamiltonian matrix (base MATLAB: schur, ordschur). In all cases the
% solution is refined by Kleinman-Newton iterations (base MATLAB: sylvester),
% so the gain agrees with scipy.linalg.solve_continuous_are to about 1e-11.
%
% Verse source of truth: orbital_docking_agent_simple_same_real.py,
% orbital_docking_controller_simple_same_real.py,
% orbital_docking_sensor_simple_same_real.py,
% orbital_docking_demo_ver_simple_same_real.py (tag tacas27-sensor-programs).

% ---------------------------------------------------------------- constants
M.n = 0.0012;
M.m = 10000;
M.u_limit = 25;
n = M.n; m = M.m;

A = [0 0 0 1 0 0;
     0 0 0 0 1 0;
     0 0 0 0 0 1;
     3*n^2 0 0 0 2*n 0;
     0 0 0 -2*n 0 0;
     0 0 -n^2 0 0 0];
B = [zeros(3); eye(3)/m];
Q = diag([100 100 100 1 1 1]);
R = 100*eye(3);

[S,g_source] = aux_care(A,B,Q,R);
g = R \ (B' * S);

M.A = A; M.B = B; M.Q = Q; M.R = R; M.S = S; M.g = g;
M.g_source = g_source;
M.care_residual = norm(A'*S + S*A - S*B*(R\(B'*S)) + Q,'fro');

fprintf('LQR gain g = R^{-1} B'' S (%s), 12 digits:\n',g_source);
for i = 1:3
    fprintf('  %s\n',strjoin(arrayfun(@(v) sprintf('% .12e',v),g(i,:),'UniformOutput',false),'  '));
end
fprintf('CARE residual (Frobenius): %.3e\n',M.care_residual);

% --------------------------------------------- closed loop over 20 states
% z = [x(1:6); r(7:12); e(13:18); timer(19); time(20)]
% w = g (target - (x + e)); NMT: target = r, r' = A r; Docking: target = 0, r' = 0
Z6 = zeros(6);
Acl_nmt  = [A - B*g,  B*g, -B*g;
            Z6,       A,    Z6;
            Z6,       Z6,   A];
Acl_dock = [A - B*g,  Z6,  -B*g;
            Z6,       Z6,   Z6;
            Z6,       Z6,   A];
M.nx = 18;
M.nz = 20;
M.A_nmt  = blkdiag(Acl_nmt, zeros(2));
M.A_dock = blkdiag(Acl_dock,zeros(2));
M.c_clock = [zeros(18,1); 1; 1];

% control before the clamp as a linear map of the 20-dim state
M.Gw_nmt  = [-g, g,          -g, zeros(3,2)];
M.Gw_dock = [-g, zeros(3,6), -g, zeros(3,2)];

% Docking dynamics with the clamp active (u = u_limit w/||w||), and the
% blended model u = kappa w with kappa = u(1) a time-varying input in
% [kappa_lo, 1]; both over the 20 states, both with one input argument as
% CORA requires (f_sat ignores it)
M.f_sat   = @(x,u) aux_f_sat(x,u,A,B,g,M.u_limit);
M.f_blend = @(x,u) aux_f_blend(x,u,A,B,g);

% -------------------------------------------------------------- initial set
x0 = [0; 85; 0; n/2*75*0.9; 0; 0];
r0 = [0; 75; 0; n/2*75;     0; 0];
M.x0 = x0; M.r0 = r0;
M.e0_rad = [2.5; 2.5; 2.5; 0; 0; 0];
c0 = [x0; r0; zeros(6,1); 0; 0];
G0 = [zeros(12,3); diag([2.5 2.5 2.5]); zeros(3,3); zeros(2,3)];
rad0 = [zeros(12,1); M.e0_rad; 0; 0];
M.z0_center = c0;
M.R0_generators = G0;

% ------------------------------------------------------------------- resets
M.reset_rad = [0.5; 0.5; 0.5; 1e-5; 1e-5; 1e-5];
M.reset_generators = [zeros(12,6); diag(M.reset_rad); zeros(2,6)];
M.M_zero_e = blkdiag(eye(12),zeros(6),eye(2));
M.M_zero_timer = blkdiag(eye(18),0,1);

% ------------------------------------------------------------ CORA objects
% only when CORA is on the path (docking_simple_sim.m does not need them)
M.has_cora = exist('linearSys','class') == 8 || exist('linearSys','file') == 2;
if M.has_cora
    % linearSys(name,A,B,c): x' = A x + B u + c, B = 0 (no input), c = clocks
    M.sys_nmt  = linearSys('docking_NMT',    M.A_nmt, zeros(20,1),M.c_clock);
    M.sys_dock = linearSys('docking_Docking',M.A_dock,zeros(20,1),M.c_clock);
    % nonlinearSys(name,fun,states,inputs); the name is also the folder of
    % the generated derivative files under CORAROOT/models/auxiliary/
    M.sys_sat   = nonlinearSys('docking_sat',  M.f_sat,  20,1);
    M.sys_blend = nonlinearSys('docking_blend',M.f_blend,20,1);
    M.R0 = zonotope(c0,G0);
    M.R0_interval = interval(c0 - rad0, c0 + rad0);
    M.reset_box = interval(-M.reset_rad, M.reset_rad);
    M.reset_box_z = zonotope(zeros(20,1),M.reset_generators);
else
    M.sys_nmt = []; M.sys_dock = []; M.sys_sat = []; M.sys_blend = [];
    M.R0 = []; M.R0_interval = []; M.reset_box = []; M.reset_box_z = [];
    warning('docking_simple_model:noCORA', ...
        'CORA is not on the MATLAB path: the CORA objects in the model are empty.');
end

% ---------------------------------------------------------------- schedule
M.T = 3600;
M.dt = 1;
M.events = struct('t',{900,1800,2700},'mode_after',{'NMT','Docking','Docking'});
M.mode_initial = 'NMT';
% continuous segments: fields t0, t1, mode (dynamics on [t0,t1]), event
% (true if at t1 the timer is zeroed and the error reset)
M.segments = aux_segments(M.events,M.T,M.mode_initial);

% initial position errors of the five simulations (MODEL.md)
M.e0_sim = [ 2.5   2.5  2.5;
            -2.5  -2.5 -2.5;
             2.5  -2.5  0;
             0     0    0;
            -1.25  2.5 -0.5];

end


% Auxiliary functions -----------------------------------------------------

function dz = aux_f_sat(z,~,A,B,g,u_limit)
% Docking dynamics with the clamp active: u = u_limit w/||w||, w = -g (x+e);
% valid where ||w|| >= u_limit; smooth where w ~= 0 (symbolic-friendly)
x = z(1:6); e = z(13:18);
w = -g*(x + e);
nw = sqrt(w(1)^2 + w(2)^2 + w(3)^2);
u = (u_limit/nw)*w;
dz = [A*x + B*u; zeros(6,1); A*e; 1; 1];
end

function dz = aux_f_blend(z,p,A,B,g)
% Docking dynamics u = kappa w with kappa = p(1) an input in [kappa_lo,1];
% over-approximates the clamped law wherever 25/||w|| >= kappa_lo
x = z(1:6); e = z(13:18);
w = -g*(x + e);
u = p(1)*w;
dz = [A*x + B*u; zeros(6,1); A*e; 1; 1];
end

function segs = aux_segments(ev,T,mode0)
% continuous segments between the events
tb = [0, [ev.t], T];
segs = struct('t0',{},'t1',{},'mode',{},'event',{});
mode = mode0;
for i = 1:numel(tb)-1
    segs(end+1) = struct('t0',tb(i),'t1',tb(i+1),'mode',mode,'event',i <= numel(ev)); %#ok<AGROW>
    if i <= numel(ev)
        mode = ev(i).mode_after;
    end
end
end

function [S,src] = aux_care(A,B,Q,R)
% stabilizing solution of A'S + SA - SBR^{-1}B'S + Q = 0

S = [];
src = '';
if exist('icare','file') == 2
    try
        S = icare(A,B,Q,R);
        if ~isempty(S) && all(isfinite(S(:)))
            src = 'icare';
        else
            S = [];
        end
    catch
        S = [];
    end
end
if isempty(S) && exist('care','file') == 2
    try
        S = care(A,B,Q,R);
        src = 'care';
    catch
        S = [];
    end
end
if isempty(S)
    S = aux_care_hamiltonian(A,B,Q,R);
    src = 'hamiltonian-schur';
end

% Kleinman-Newton refinement: with K = R^{-1}B'S and Acl = A - BK solve the
% Lyapunov equation Acl' X + X Acl = -(Q + K'RK); sylvester(P,Q,C) solves
% P*X + X*Q = C (base MATLAB)
for it = 1:8
    K = R \ (B'*S);
    Acl = A - B*K;
    S_new = sylvester(Acl',Acl,-(Q + K'*R*K));
    S_new = (S_new + S_new')/2;
    converged = norm(S_new - S,'fro') <= 1e-14*norm(S,'fro');
    S = S_new;
    if converged
        break
    end
end
src = [src '+newton'];

end

function S = aux_care_hamiltonian(A,B,Q,R)
% stable invariant subspace of the Hamiltonian matrix via ordered real Schur
% form; S = U2 U1^{-1} (base MATLAB only)

nn = size(A,1);
H = [A, -B*(R\B'); -Q, -A'];
[U,T] = schur(H,'real');
[US,~] = ordschur(U,T,'lhp');
U1 = US(1:nn,1:nn);
U2 = US(nn+1:2*nn,1:nn);
S = U2 / U1;
S = (S + S')/2;

end

% ------------------------------ END OF CODE ------------------------------
