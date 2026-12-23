function res = docking_simple_verify(outdir,varargin)
% docking_simple_verify - reachability analysis of the simplified docking
%    benchmark with CORA, sequential form: reach on each segment between two
%    ground updates, the update applied to the final time-point zonotope as a
%    linear map (timer := 0, e := 0) plus the Minkowski sum with the
%    fresh-error box. The NMT phase is the linear closed loop (linearSys); on
%    the Docking phase the 2-norm clamp of the thrust is active, and each
%    step is computed with the model that is valid on the whole reachable set
%    of that step (see below).
%
% Syntax:
%    res = docking_simple_verify()
%    res = docking_simple_verify(outdir)
%    res = docking_simple_verify(outdir,'timeStep',1,'taylorTerms',4, ...
%             'zonotopeOrder',20,'nl_zonotopeOrder',50,'nl_taylorTerms',4, ...
%             'nl_tensorOrder',2,'nl_block',10,'nl_simplify','none')
%
% Inputs:
%    outdir - directory for reach_hull.csv, diam.csv, result.json
%             (default: directory of this file)
%    name-value pairs:
%       timeStep, taylorTerms, zonotopeOrder - CORA options of the linear
%             segments (defaults 1, 4, 20 as in CORA's
%             example_linear_reach_01_5dim.m; linAlg is 'standard')
%       nl_zonotopeOrder, nl_taylorTerms, nl_tensorOrder - CORA options of
%             the nonlinearSys steps (defaults 50, 4, 2 as in CORA's
%             example_nonlinear_reach_01_tank.m; alg is 'lin')
%       nl_block - number of steps per reach call of the saturated model
%             (default 10)
%       nl_simplify - options.lagrangeRem.simplify for the symbolic
%             derivatives ('none' default, 'simplify' as in the tank example)
%
% Outputs:
%    res - struct with the content of result.json plus the arrays t (0..T),
%          lo, hi (hull of the time-point sets alive at t, 18 coordinates),
%          diam_l1, width_inf (time-point sets, max over the sets alive at
%          t), diam_l1_ti, width_inf_ti, w_hi_ti, w_lo_ti (time-interval set
%          of the step starting at t), w_hi_tp, w_lo_tp (time-point set at t),
%          model_ti (model of the step starting at t)
%
% Models on the Docking phase. With w = -g (x + e) the Verse thrust is
% u = w if ||w|| <= 25 and u = 25 w/||w|| otherwise. For the step [t,t+1]
% starting from the zonotope Z the script picks, from the sound bounds
% [w_lo, w_hi] on ||w|| over Z (|Gw c| -/+ sum_j |Gw g_j|):
%    'sat'   (w_lo >= 25): nonlinearSys with u = 25 w/||w||;
%    'lin'   (w_hi <= 25): linearSys with u = w;
%    'blend' (otherwise):  nonlinearSys with u = kappa w, kappa a
%            time-varying input in [kappa_lo, 1].
% The step is accepted only if the computed time-interval set R confirms the
% model on all of R: w_lo(R) >= 25 for 'sat', w_hi(R) <= 25 for 'lin',
% w_hi(R) <= 25/kappa_lo for 'blend' (then kappa(x) = min(1,25/||w(x)||)
% lies in [kappa_lo,1] for every x in R). Since the model then coincides
% with (or contains) the Verse dynamics on R, R over-approximates the
% reachable set of the Verse model on that step. A rejected 'sat' or 'lin'
% step is recomputed as 'blend'; a rejected 'blend' step lowers kappa_lo and
% repeats (kappa_lo = 0 is always sound). 'lin' runs to the end of the
% segment and keeps the prefix of accepted steps; 'sat' runs nl_block steps
% at a time.
%
% Why not a hybridAutomaton: the transitions are time-triggered at the step
% boundaries (900, 1800, 2700); applying the reset to the time-point set at
% that instant reproduces the Verse semantics exactly, while
% hybridAutomaton/reach would enclose the intersection of the time-interval
% sets with the guard hyperplane (options guardIntersect/enclose/guardOrder)
% and make the jump time an interval. The clamp boundary ||w|| = 25 would be
% a levelSet guard between a nonlinear and a linear location; the per-step
% model selection above handles it without a guard intersection.
%
% Metric (Verse reference data, 18 physical states, clocks excluded): at
% each t the L1 diameter of the interval hull of each time-point set alive
% at t (the set before and the set after a ground update at an update
% time), the step value is the maximum over these sets; F/I = value at
% 3600 / 15, A/I = mean over t = 0..3600 / 15. The *_timeint columns of
% diam.csv hold the same for the time-interval set of the step [t,t+1],
% which is what the Verse per-step rectangles report.

thisdir = fileparts(mfilename('fullpath'));
if nargin < 1 || isempty(outdir)
    outdir = thisdir;
end
if ~isfolder(outdir)
    mkdir(outdir);
end
if ~(exist('linearSys','class') == 8 || exist('linearSys','file') == 2)
    error('docking_simple_verify:noCORA', ...
        'CORA is not on the MATLAB path. Run addpath(genpath(<CORA root>)) first.');
end

% settings
cfg = struct('timeStep',1,'taylorTerms',4,'zonotopeOrder',20, ...
    'nl_zonotopeOrder',50,'nl_taylorTerms',4,'nl_tensorOrder',2,'nl_block',10, ...
    'nl_simplify','none');
for i = 1:2:numel(varargin)
    cfg.(varargin{i}) = varargin{i+1};
end
lin_opts = struct('timeStep',cfg.timeStep,'taylorTerms',cfg.taylorTerms, ...
    'zonotopeOrder',cfg.zonotopeOrder,'linAlg','standard','verbose',false);
nl_opts = struct('timeStep',cfg.timeStep,'taylorTerms',cfg.nl_taylorTerms, ...
    'zonotopeOrder',cfg.nl_zonotopeOrder,'alg','lin','tensorOrder',cfg.nl_tensorOrder, ...
    'verbose',false);
if ~strcmp(cfg.nl_simplify,'none')
    nl_opts.lagrangeRem.simplify = cfg.nl_simplify;
end

M = docking_simple_model();
T = M.T;
dt = M.dt;
nx = M.nx;
segs = M.segments;
names = {'x','y','z','vx','vy','vz','rx','ry','rz','rvx','rvy','rvz', ...
    'ex','ey','ez','evx','evy','evz'};

% records
H.nx = nx; H.u_limit = M.u_limit;
H.lo = inf(T+1,nx);  H.hi = -inf(T+1,nx);  H.nsets = zeros(T+1,1);
H.diam_l1 = zeros(T+1,1);  H.width_inf = zeros(T+1,1);
H.w_hi_tp = zeros(T+1,1);  H.w_lo_tp = inf(T+1,1);
H.diam_l1_ti = NaN(T+1,1);  H.width_inf_ti = NaN(T+1,1);
H.w_hi_ti = NaN(T+1,1);  H.w_lo_ti = NaN(T+1,1);
H.model_ti = repmat({''},T+1,1);
H.calls = struct('t0',{},'t1',{},'model',{},'steps',{},'accepted',{},'reach_s',{}, ...
    'generators_end',{},'kappa_lo',{});
H.t_lin = 0; H.t_nl = 0;

t_total_timer = tic;

% warm-up: one short reach of each nonlinear model generates the symbolic
% derivative files (CORAROOT/models/auxiliary/<name>/) with exactly the
% options used below, so that the timed calls reuse them
tw = tic;
aux_warmup(M,nl_opts);
t_warmup = toc(tw);
fprintf('derivative generation / warm-up of the nonlinear models: %.2f s\n',t_warmup);

Z = M.R0;
for s = 1:numel(segs)
    t0 = segs(s).t0; t1 = segs(s).t1;
    if strcmp(segs(s).mode,'NMT')
        [H,Z,k] = aux_run_linear(M.sys_nmt,M.Gw_nmt,Z,t0,t1,lin_opts,H);
        if ~isempty(k)
            error('docking_simple_verify:nmtClamp', ...
                ['The bound on ||w|| exceeds u_limit at t = %d in the NMT phase; ' ...
                 'the NMT phase is modeled as linear only.'],t0 + (k-1)*dt);
        end
    else
        [H,Z] = aux_run_docking(M,Z,t0,t1,lin_opts,nl_opts,cfg.nl_block,H);
    end
    fprintf('segment [%4d,%4d] %-7s done; %d generators\n',t0,t1,segs(s).mode,size(generators(Z),2));
    if segs(s).event
        % ground update at t1: timer := 0, e := fresh box
        Z = M.M_zero_timer * (M.M_zero_e * Z) + M.reset_box_z;
    end
end
t_total = toc(t_total_timer);
t_reach = H.t_lin + H.t_nl;

% metrics (18 states, time-point sets)
diam_0 = 15;
FI = H.diam_l1(end)/diam_0;
AI = mean(H.diam_l1)/diam_0;
w_hi_max = max(H.w_hi_ti,[],'omitnan');
[~,iw] = max(H.w_hi_ti);
above = find(H.w_hi_ti > M.u_limit) - 1;
above_lo = find(H.w_lo_ti > M.u_limit) - 1;
model_intervals = aux_intervals_of_labels(H.model_ti(1:T));

fprintf('\nreachability time (reach calls only): %.3f s (linear %.3f s, nonlinear %.3f s); total incl. warm-up, resets and bookkeeping: %.3f s\n', ...
    t_reach,H.t_lin,H.t_nl,t_total);
fprintf('L1 diameter (18 states): initial %.4f, final %.4f, mean %.4f  ->  F/I %.5f, A/I %.5f\n', ...
    H.diam_l1(1),H.diam_l1(end),mean(H.diam_l1),FI,AI);
fprintf('infinity-norm width: final %.4f, max %.4f\n',H.width_inf(end),max(H.width_inf));
fprintf('bound on ||w||_2 (before the clamp) over the time-interval sets: max %.4f at t = %d; above %g on %d steps', ...
    w_hi_max,iw-1,M.u_limit,numel(above));
if ~isempty(above)
    fprintf(' (t = %d ... %d)',min(above),max(above));
end
fprintf('\nmodels per step:');
for i = 1:size(model_intervals,1)
    fprintf(' %s [%d,%d]',model_intervals{i,3},model_intervals{i,1},model_intervals{i,2});
end
fprintf('\n');

% ----------------------------------------------------------------- outputs
t = (0:T)';

fid = fopen(fullfile(outdir,'reach_hull.csv'),'w');
hdr = cell(1,2*nx);
for j = 1:nx
    hdr{2*j-1} = [names{j} '_lo']; hdr{2*j} = [names{j} '_hi'];
end
fprintf(fid,'t,%s\n',strjoin(hdr,','));
fmt = ['%d',repmat(',%.12g',1,2*nx),'\n'];
for i = 1:T+1
    row = zeros(1,2*nx);
    row(1:2:end) = H.lo(i,:); row(2:2:end) = H.hi(i,:);
    fprintf(fid,fmt,t(i),row);
end
fclose(fid);

fid = fopen(fullfile(outdir,'diam.csv'),'w');
fprintf(fid,'t,diam_l1,width_inf,diam_l1_timeint,width_inf_timeint,w_upper_timeint,w_lower_timeint,w_upper_timepoint,w_lower_timepoint,model\n');
for i = 1:T+1
    fprintf(fid,'%d,%.12g,%.12g,%.12g,%.12g,%.12g,%.12g,%.12g,%.12g,%s\n',t(i), ...
        H.diam_l1(i),H.width_inf(i),H.diam_l1_ti(i),H.width_inf_ti(i), ...
        H.w_hi_ti(i),H.w_lo_ti(i),H.w_hi_tp(i),H.w_lo_tp(i),H.model_ti{i});
end
fclose(fid);

% result.json
res = struct();
res.tool = 'CORA';
res.cora_version = aux_try(@() CORAVERSION(),'unknown');
res.cora_git = aux_git_describe();
res.matlab_version = version;
res.matlab_release = version('-release');
res.hostname = aux_hostname();
res.cpu_model = aux_cpu_model();
res.computer = computer;
res.timestamp = char(datetime('now','Format','yyyy-MM-dd HH:mm:ss'));
res.api_path = ['sequential: linearSys/reach (NMT phase and the Docking steps with ||w|| <= 25), ' ...
    'nonlinearSys/reach with u = 25 w/||w|| (steps with ||w|| >= 25 on the whole set) and with ' ...
    'u = kappa w, kappa in [kappa_lo,1] a time-varying input (steps on which the set straddles ' ...
    '||w|| = 25); ground updates as a linear map (*) plus Minkowski sum (+) on zonotopes'];
res.runtime_s = t_reach;
res.runtime_linear_s = H.t_lin;
res.runtime_nonlinear_s = H.t_nl;
res.runtime_total_s = t_total;
res.derivatives_warmup_s = t_warmup;
res.horizon_s = T;
res.time_step_s = dt;
res.diam_0 = diam_0;
res.F_I = FI;
res.A_I = AI;
res.diam_final = H.diam_l1(end);
res.diam_mean = mean(H.diam_l1);
res.width_inf_final = H.width_inf(end);
res.width_inf_max = max(H.width_inf);
res.F_I_timeint = H.diam_l1_ti(T)/diam_0;
res.A_I_timeint = mean(H.diam_l1_ti(1:T))/diam_0;
res.metric_note = ['18 physical states, clocks excluded; F_I, A_I, diam_* from the interval hull of the ' ...
    'time-point sets (max over the sets alive at t, mean over t = 0..3600); *_timeint from the ' ...
    'time-interval set of the step [t,t+1], mean over t = 0..3599'];
res.u_limit = M.u_limit;
res.u_bound_max = w_hi_max;
res.u_bound_argmax_t = iw - 1;
res.u_bound_steps_above_limit = numel(above);
res.u_bound_intervals_above_limit = aux_intervals(above);
res.u_lower_bound_intervals_above_limit = aux_intervals(above_lo);
res.u_bound_note = ['per step, sound upper (w_upper) and lower (w_lower) bounds on ||w||_2 = ||g(target - x - e)||_2 ' ...
    'before the clamp over the time-interval reachable set (|Gw c| +/- sum_j |Gw g_j| for the zonotope (c,G)); ' ...
    'the thrust itself satisfies ||u|| = min(||w||,25) <= 25 by construction of the models'];
res.model_intervals = model_intervals;
res.reach_calls = H.calls;
res.g = M.g;
res.g_12digits = arrayfun(@(v) sprintf('%.12e',v),M.g,'UniformOutput',false);
res.g_source = M.g_source;
res.care_residual = M.care_residual;
res.settings = struct('linear',lin_opts,'nonlinear',nl_opts,'nl_block',cfg.nl_block, ...
    'reductionTechnique','girard (CORA default)','states',M.nz, ...
    'initial_set','zonotope, 3 generators (ex,ey,ez radius 2.5)', ...
    'reset','timer := 0, e := 0, then + box [-0.5,0.5]^3 x [-1e-5,1e-5]^3', ...
    'ground_update_times',[M.events.t]);
res.deviations = { ...
    ['The clocks timer and time are the states 19 and 20 (derivative 1 via the affine term of linearSys / ' ...
     'the last two components of the nonlinear dynamics); the guard timer >= 900 is not evaluated, the ground ' ...
     'updates are applied at t = 900, 1800, 2700 as in the Verse reference data (transitions.json), not one step later ' ...
     'as MODEL.md states.'], ...
    ['The clamp is active on the Docking phase (MODEL.md expected it inactive); the steps are computed with the ' ...
     'saturated, blended or linear model as described in docking_simple_verify.m, see model_intervals.'], ...
    ['At an update time t the set before and the set after the update are both counted as alive at t; the ' ...
     'step [t,t+1] is covered by the post-update set only (Verse additionally carries a one-step transient node ' ...
     'with the pre-update error over [t,t+1]).'], ...
    ['The L1 diameter is over the 18 physical states (clocks excluded), as the *_state18 values of the Verse ' ...
     'result.json; the paper''s 1.178 includes the clock widths.']};

txt = aux_jsonencode(res);
fid = fopen(fullfile(outdir,'result.json'),'w');
fprintf(fid,'%s\n',txt);
fclose(fid);

% arrays for the caller
res.t = t;
res.lo = H.lo; res.hi = H.hi; res.nsets = H.nsets;
res.diam_l1 = H.diam_l1; res.width_inf = H.width_inf;
res.diam_l1_ti = H.diam_l1_ti; res.width_inf_ti = H.width_inf_ti;
res.w_hi_ti = H.w_hi_ti; res.w_lo_ti = H.w_lo_ti;
res.w_hi_tp = H.w_hi_tp; res.w_lo_tp = H.w_lo_tp;
res.model_ti = H.model_ti;

fprintf('written: %s\n',fullfile(outdir,'reach_hull.csv'));
fprintf('written: %s\n',fullfile(outdir,'diam.csv'));
fprintf('written: %s\n',fullfile(outdir,'result.json'));

end


% Auxiliary functions: reachability ---------------------------------------

function aux_warmup(M,nl_opts)
% one-step reach of each nonlinear model on a small set far from w = 0, so
% that CORA generates (or finds) the derivative files before the timed calls
c = M.z0_center;                       % x = (0,85,0,...): ||w|| about 85
Zw = zonotope(c,[1e-3*eye(6); zeros(14,6)]);
params = struct('R0',Zw,'tStart',0,'tFinal',nl_opts.timeStep);
try
    reach(M.sys_sat,params,nl_opts);
catch ME
    warning('docking_simple_verify:warmup','warm-up of sys_sat failed: %s',ME.message);
end
params.U = zonotope(interval(0.5,1));
try
    reach(M.sys_blend,params,nl_opts);
catch ME
    warning('docking_simple_verify:warmup','warm-up of sys_blend failed: %s',ME.message);
end
end

function [H,Z,kfail] = aux_run_linear(sys,Gw,Z,t0,t1,lin_opts,H)
% linear reach over [t0,t1]; keeps the steps up to the first one whose
% time-interval set violates ||w|| <= u_limit (kfail = index of that step,
% [] if none); Z = time-point set at the end of the accepted prefix
params = struct('R0',Z,'tStart',t0,'tFinal',t1);
tr = tic;
R = reach(sys,params,lin_opts);
tr = toc(tr);
H.t_lin = H.t_lin + tr;
R = aux_single(R);
kfail = aux_first_violation(R,Gw,'lin',H.u_limit);
nsteps = numel(R.timeInterval.set);
if isempty(kfail)
    nacc = nsteps;
else
    nacc = kfail - 1;
end
H = aux_harvest(H,R,Gw,'lin',nacc);
Z = R.timePoint.set{nacc+1};
H.calls(end+1) = struct('t0',t0,'t1',t1,'model','lin','steps',nsteps,'accepted',nacc, ...
    'reach_s',tr,'generators_end',size(generators(Z),2),'kappa_lo',NaN);
end

function [H,Z] = aux_run_docking(M,Z,t0,t1,lin_opts,nl_opts,block,H)
% Docking phase: per-step model selection among 'sat', 'lin', 'blend'
dt = lin_opts.timeStep;
ul = M.u_limit;
Gw = M.Gw_dock;
t = t0;
force_blend = false;
while t < t1 - 1e-9*dt
    [wlo,whi] = aux_w_bounds(Z,Gw);
    if force_blend
        model = 'blend';
        force_blend = false;
    elseif wlo >= ul
        model = 'sat';
    elseif whi <= ul
        model = 'lin';
    else
        model = 'blend';
    end

    switch model
        case 'lin'
            [H,Z,kfail] = aux_run_linear(M.sys_dock,Gw,Z,t,t1,lin_opts,H);
            if isempty(kfail)
                t = t1;
            elseif kfail == 1
                force_blend = true;          % no progress: this step needs 'blend'
            else
                t = t + (kfail-1)*dt;
            end

        case 'sat'
            tEnd = min(t1,t + block*dt);
            params = struct('R0',Z,'tStart',t,'tFinal',tEnd);
            tr = tic;
            R = reach(M.sys_sat,params,nl_opts);
            tr = toc(tr);
            H.t_nl = H.t_nl + tr;
            R = aux_single(R);
            kfail = aux_first_violation(R,Gw,'sat',ul);
            nsteps = numel(R.timeInterval.set);
            if isempty(kfail)
                nacc = nsteps;
            else
                nacc = kfail - 1;
            end
            H = aux_harvest(H,R,Gw,'sat',nacc);
            Z = R.timePoint.set{nacc+1};
            H.calls(end+1) = struct('t0',t,'t1',tEnd,'model','sat','steps',nsteps,'accepted',nacc, ...
                'reach_s',tr,'generators_end',size(generators(Z),2),'kappa_lo',NaN);
            t = t + nacc*dt;
            if nacc == 0
                force_blend = true;
            end

        case 'blend'
            % one step with kappa in [kappa_lo,1]; accepted when the
            % time-interval set satisfies w_hi <= u_limit/kappa_lo
            klo = ul/(1.05*max(whi,ul));
            accepted = false;
            for it = 1:8
                params = struct('R0',Z,'tStart',t,'tFinal',t + dt,'U',zonotope(interval(klo,1)));
                tr = tic;
                R = reach(M.sys_blend,params,nl_opts);
                tr = toc(tr);
                H.t_nl = H.t_nl + tr;
                R = aux_single(R);
                [~,whi_ti] = aux_w_bounds(R.timeInterval.set{1},Gw);
                accepted = klo == 0 || whi_ti <= ul/klo;
                H.calls(end+1) = struct('t0',t,'t1',t + dt,'model','blend','steps',1,'accepted',double(accepted), ...
                    'reach_s',tr,'generators_end',size(generators(R.timePoint.set{end}),2),'kappa_lo',klo);
                if accepted
                    break
                end
                klo = min(0.8*klo,(ul/whi_ti)*(1 - 1e-6));
                if it == 7
                    klo = 0;                 % always sound: kappa in [0,1]
                end
            end
            if ~accepted
                error('docking_simple_verify:blend','blend step at t = %g not accepted',t);
            end
            H = aux_harvest(H,R,Gw,'blend',1);
            Z = R.timePoint.set{end};
            t = t + dt;
    end
end
end

function R = aux_single(R)
% the computations here never split sets (options.maxError = Inf)
if numel(R) ~= 1
    error('docking_simple_verify:split','reach returned %d reachSet objects (set splitting); not supported here',numel(R));
end
end

function k = aux_first_violation(R,Gw,model,ul)
% index of the first time-interval set on which the model is not confirmed
k = [];
ti = R.timeInterval;
for j = 1:numel(ti.set)
    [wlo,whi] = aux_w_bounds(ti.set{j},Gw);
    switch model
        case 'lin'
            bad = whi > ul;
        case 'sat'
            bad = wlo < ul;
        otherwise
            bad = false;
    end
    if bad
        k = j;
        return
    end
end
end

function H = aux_harvest(H,R,Gw,label,nacc)
% record the time-point sets 1..nacc+1 and the time-interval sets 1..nacc
tp = R.timePoint;
for j = 1:nacc+1
    t = round(aux_time(tp.time{j}));
    [l,h] = aux_bounds(tp.set{j},H.nx);
    H.lo(t+1,:) = min(H.lo(t+1,:),l');
    H.hi(t+1,:) = max(H.hi(t+1,:),h');
    H.nsets(t+1) = H.nsets(t+1) + 1;
    H.diam_l1(t+1) = max(H.diam_l1(t+1),sum(h - l));
    H.width_inf(t+1) = max(H.width_inf(t+1),max(h - l));
    [wlo,whi] = aux_w_bounds(tp.set{j},Gw);
    H.w_hi_tp(t+1) = max(H.w_hi_tp(t+1),whi);
    H.w_lo_tp(t+1) = min(H.w_lo_tp(t+1),wlo);
end
ti = R.timeInterval;
for j = 1:nacc
    t = round(aux_time(ti.time{j}));
    [l,h] = aux_bounds(ti.set{j},H.nx);
    H.diam_l1_ti(t+1) = sum(h - l);
    H.width_inf_ti(t+1) = max(h - l);
    [wlo,whi] = aux_w_bounds(ti.set{j},Gw);
    H.w_hi_ti(t+1) = whi;
    H.w_lo_ti(t+1) = wlo;
    H.model_ti{t+1} = label;
end
end

function t = aux_time(x)
% numeric time of a time-point entry (numeric) or start of a time-interval
% entry (CORA interval)
if isa(x,'interval')
    t = infimum(x);
else
    t = x;
end
t = t(1);
end

function [l,h] = aux_bounds(S,nx)
% interval hull of the first nx coordinates of a CORA set
I = interval(S);
l = infimum(I); h = supremum(I);
l = l(1:nx); h = h(1:nx);
l = l(:); h = h(:);
end

function [wlo,whi] = aux_w_bounds(S,Gw)
% sound bounds on ||Gw z||_2 over the set S: for a zonotope (c,G)
% ||Gw c|| -/+ sum_j ||Gw g_j|| (triangle inequality)
if ~isa(S,'zonotope')
    try
        S = zonotope(S);
    catch
        S = zonotope(interval(S));
    end
end
c = center(S);
G = generators(S);
nc = norm(Gw*c);
sg = 0;
if ~isempty(G)
    sg = sum(sqrt(sum((Gw*G).^2,1)));
end
whi = nc + sg;
wlo = max(0,nc - sg);
end


% Auxiliary functions: bookkeeping ----------------------------------------

function iv = aux_intervals(idx)
% maximal runs of consecutive integers as rows [first last]
iv = zeros(0,2);
if isempty(idx)
    return
end
idx = sort(idx(:))';
start = idx(1); prev = idx(1);
for i = 2:numel(idx)
    if idx(i) ~= prev + 1
        iv(end+1,:) = [start prev]; %#ok<AGROW>
        start = idx(i);
    end
    prev = idx(i);
end
iv(end+1,:) = [start prev];
end

function iv = aux_intervals_of_labels(labels)
% maximal runs of equal labels as rows {first, last, label}
iv = cell(0,3);
if isempty(labels)
    return
end
start = 0; cur = labels{1};
for i = 2:numel(labels)
    if ~strcmp(labels{i},cur)
        iv(end+1,:) = {start, i-2, cur}; %#ok<AGROW>
        start = i-1; cur = labels{i};
    end
end
iv(end+1,:) = {start, numel(labels)-1, cur};
end

function v = aux_try(f,default)
try
    v = f();
catch
    v = default;
end
end

function s = aux_git_describe()
s = '';
try
    root = CORAROOT;
    [st,txt] = system(sprintf('git -C "%s" describe --tags --always',root));
    if st == 0
        s = strtrim(txt);
    end
catch
end
end

function hn = aux_hostname()
hn = '';
try
    [st,txt] = system('hostname');
    if st == 0
        hn = strtrim(txt);
    end
catch
end
if isempty(hn)
    hn = getenv('HOSTNAME');
end
end

function cpu = aux_cpu_model()
cpu = '';
try
    if isunix && ~ismac && isfile('/proc/cpuinfo')
        txt = fileread('/proc/cpuinfo');
        tok = regexp(txt,'model name\s*:\s*([^\n]+)','tokens','once');
        if ~isempty(tok)
            cpu = strtrim(tok{1});
        end
    elseif ismac
        [st,txt] = system('sysctl -n machdep.cpu.brand_string');
        if st == 0
            cpu = strtrim(txt);
        end
    end
catch
end
end

function txt = aux_jsonencode(s)
try
    txt = jsonencode(s,'PrettyPrint',true);
catch
    txt = jsonencode(s);
end
end

% ------------------------------ END OF CODE ------------------------------
