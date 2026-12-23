function out = docking_simple_sim(outdir,verse,ks)
% docking_simple_sim - simulates the nonlinear closed loop of the simplified
%    docking benchmark (2-norm clamp of u at 25, as in the Verse agent's
%    TC_simulate) for the five initial errors of MODEL.md with the discrete
%    schedule of the Verse reference data: ground updates in force at
%    t = 900, 1800 (switch to Docking) and 2700, each resetting the error.
%
% Syntax:
%    out = docking_simple_sim()
%    out = docking_simple_sim(outdir)
%    out = docking_simple_sim(outdir,verse)
%    out = docking_simple_sim(outdir,verse,ks)
%
% Inputs:
%    outdir - directory for sim_k.csv (default: directory of this file)
%    verse  - '' (default): the error is reset to 0 at 900, 1800, 2700;
%             a directory holding the Verse outputs: the post-reset errors
%             are taken from <verse>/sim_resets.json (runs(k).resets(i).e_after)
%             or, if that file is absent, from the e columns of the row at the
%             reset time of <verse>/sim_k.csv (the last such row); the
%             maximum absolute difference per coordinate against
%             <verse>/sim_k.csv is printed when that file exists;
%             a file path: a single Verse sim_k.csv for the single k in ks
%    ks     - vector of simulation indices (default 1:5)
%
% Outputs:
%    out - struct array over ks with fields k, e0, wmax (max ||w||_2 before
%          the clamp at the integer output times), n_clamped (number of
%          integer times with ||w|| > u_limit), t_clamped_first,
%          t_clamped_last, reset_values (3x6), maxdiff (1x18 against the
%          Verse file, NaN without one), csv (path written)
%
% Output format (MODEL.md): rows t = 0,1,...,3600 with columns
%    t,x,y,z,vx,vy,vz,rx,ry,rz,rvx,rvy,rvz,ex,ey,ez,evx,evy,evz
% The row at a reset time (900, 1800, 2700) holds the post-reset state, as
% the Verse sim_k.csv does.
%
% Integrator: ode45 with RelTol 1e-9, AbsTol 1e-12 (the Verse agent uses
% scipy's Radau with the same tolerances). The right-hand side is fair_ode
% of OrbitalAgent.TC_simulate: w = g (target - (x + e)), u = w if
% ||w|| <= 25 else 25 w/||w||, x' = A x + B u, e' = A e, r' = A r (NMT) or
% 0 (Docking), target = r (NMT) or 0 (Docking).

thisdir = fileparts(mfilename('fullpath'));
if nargin < 1 || isempty(outdir)
    outdir = thisdir;
end
if nargin < 2
    verse = '';
end
if nargin < 3 || isempty(ks)
    ks = 1:5;
end
if ~isfolder(outdir)
    mkdir(outdir);
end

M = docking_simple_model();
names = {'x','y','z','vx','vy','vz','rx','ry','rz','rvx','rvy','rvz', ...
    'ex','ey','ez','evx','evy','evz'};
odeopts = odeset('RelTol',1e-9,'AbsTol',1e-12);
segs = M.segments;
nev = numel(M.events);

% reset values of the Verse runs (sim_resets.json), if available
resets_json = [];
if ~isempty(verse) && isfolder(verse) && isfile(fullfile(verse,'sim_resets.json'))
    resets_json = jsondecode(fileread(fullfile(verse,'sim_resets.json')));
    fprintf('reset values from %s\n',fullfile(verse,'sim_resets.json'));
end

out = struct('k',{},'e0',{},'wmax',{},'n_clamped',{},'t_clamped_first',{}, ...
    't_clamped_last',{},'reset_values',{},'maxdiff',{},'csv',{});

for ik = 1:numel(ks)
    k = ks(ik);
    e0 = [M.e0_sim(k,:)'; 0; 0; 0];
    z = [M.x0; M.r0; e0];

    % Verse CSV for this k (optional)
    V = [];
    if ~isempty(verse)
        if isfolder(verse)
            vfile = fullfile(verse,sprintf('sim_%d.csv',k));
        else
            vfile = verse;
        end
        if isfile(vfile)
            V = aux_read_csv(vfile);
            fprintf('k=%d: Verse file %s (%d rows)\n',k,vfile,size(V,1));
        else
            fprintf('k=%d: Verse file %s not found\n',k,vfile);
        end
    end

    % post-reset error values for the events
    reset_values = zeros(nev,6);
    reset_src = 'zero';
    if ~isempty(resets_json)
        reset_values = aux_resets_from_json(resets_json,k,[M.events.t]);
        reset_src = 'sim_resets.json';
    elseif ~isempty(V)
        for i = 1:nev
            idx = find(abs(V(:,1) - M.events(i).t) < 1e-6,1,'last');
            if isempty(idx)
                error('docking_simple_sim:noRow','Verse file has no row at t = %d',M.events(i).t);
            end
            reset_values(i,:) = V(idx,14:19);
        end
        reset_src = 'sim_k.csv rows at the reset times';
    end

    rows = zeros(M.T+1,19);
    rows(1,:) = [0, z'];
    wmax = 0;
    clamped_t = [];

    for s = 1:numel(segs)
        t0 = segs(s).t0; t1 = segs(s).t1;
        docking = strcmp(segs(s).mode,'Docking');
        tspan = t0:M.dt:t1;
        [tt,zz] = ode45(@(t,z) aux_rhs(z,docking,M),tspan,z,odeopts);
        % with exactly two output times ode45 returns every internal step
        if numel(tspan) == 2
            tt = tt([1 end]); zz = zz([1 end],:);
        end
        for i = 2:numel(tt)
            ti = round(tt(i));
            rows(ti+1,:) = [ti, zz(i,:)];
        end
        z = zz(end,:)';
        if segs(s).event
            z(13:18) = reset_values(s,:)';
            rows(t1+1,:) = [t1, z'];
            fprintf('k=%d: reset at t=%d (%s), e := [%s]\n',k,t1,reset_src, ...
                strjoin(arrayfun(@(v) sprintf('%.6g',v),reset_values(s,:),'UniformOutput',false),' '));
        end
    end

    % ||w|| before the clamp at the integer times (mode of the step starting there)
    for i = 1:size(rows,1)
        ti = rows(i,1);
        docking = ti >= M.events(2).t;
        wn = aux_wnorm(rows(i,2:19)',docking,M);
        wmax = max(wmax,wn);
        if wn > M.u_limit
            clamped_t(end+1) = ti; %#ok<AGROW>
        end
    end

    % write sim_k.csv
    csvpath = fullfile(outdir,sprintf('sim_%d.csv',k));
    fid = fopen(csvpath,'w');
    if fid < 0
        error('docking_simple_sim:write','Cannot open %s for writing',csvpath);
    end
    fprintf(fid,'t,%s\n',strjoin(names,','));
    fmt = ['%d',repmat(',%.15g',1,18),'\n'];
    for i = 1:size(rows,1)
        fprintf(fid,fmt,rows(i,1),rows(i,2:end));
    end
    fclose(fid);

    % comparison with the Verse file
    maxdiff = NaN(1,18);
    if ~isempty(V)
        maxdiff = zeros(1,18);
        for i = 1:size(rows,1)
            idx = find(abs(V(:,1) - rows(i,1)) < 1e-6,1,'last');
            if ~isempty(idx)
                maxdiff = max(maxdiff,abs(V(idx,2:19) - rows(i,2:19)));
            end
        end
        fprintf('k=%d: max |CORA sim - Verse sim| per coordinate:\n',k);
        for j = 1:18
            fprintf('   %-4s %.3e\n',names{j},maxdiff(j));
        end
    end

    if isempty(clamped_t)
        tcf = NaN; tcl = NaN;
    else
        tcf = min(clamped_t); tcl = max(clamped_t);
    end
    fprintf('k=%d: max ||w||_2 before the clamp at integer times = %.6g (u_limit %g); clamp active at %d integer times', ...
        k,wmax,M.u_limit,numel(clamped_t));
    if ~isempty(clamped_t)
        fprintf(' (t = %d ... %d)',tcf,tcl);
    end
    fprintf('\n   final x = [%s]\n',strjoin(arrayfun(@(v) sprintf('%.6e',v), ...
        rows(end,2:7),'UniformOutput',false),' '));

    out(end+1) = struct('k',k,'e0',M.e0_sim(k,:),'wmax',wmax, ...
        'n_clamped',numel(clamped_t),'t_clamped_first',tcf,'t_clamped_last',tcl, ...
        'reset_values',reset_values,'maxdiff',maxdiff,'csv',csvpath); %#ok<AGROW>
end

end


% Auxiliary functions -----------------------------------------------------

function dz = aux_rhs(z,docking,M)
% fair_ode of OrbitalAgent.TC_simulate, state [x; r; e]
x = z(1:6); r = z(7:12); e = z(13:18);
if docking
    target = zeros(6,1);
else
    target = r;
end
u = M.g * (target - (x + e));
un = norm(u);
if un > M.u_limit
    u = u * (M.u_limit/un);
end
dx = M.A*x + M.B*u;
de = M.A*e;
if docking
    dr = zeros(6,1);
else
    dr = M.A*r;
end
dz = [dx; dr; de];
end

function wn = aux_wnorm(z,docking,M)
% ||w||_2 before the clamp
if docking
    target = zeros(6,1);
else
    target = z(7:12);
end
wn = norm(M.g * (target - (z(1:6) + z(13:18))));
end

function V = aux_read_csv(path)
% numeric matrix of a CSV with one header line
if exist('readmatrix','file') == 2
    V = readmatrix(path);
else
    V = dlmread(path,',',1,0);
end
% drop rows that are entirely NaN (e.g., an unparsed header)
V = V(~all(isnan(V),2),:);
if size(V,2) < 19
    error('docking_simple_sim:csv','%s has %d columns, expected 19',path,size(V,2));
end
end

function vals = aux_resets_from_json(J,k,tev)
% post-reset errors of run k at the event times from the decoded
% sim_resets.json (fields runs(i).k, runs(i).resets(j).t, .e_after)
vals = zeros(numel(tev),6);
runs = J.runs;
found = false;
for i = 1:numel(runs)
    if iscell(runs), run = runs{i}; else, run = runs(i); end
    if run.k ~= k
        continue
    end
    found = true;
    rs = run.resets;
    for j = 1:numel(tev)
        hit = false;
        for q = 1:numel(rs)
            if iscell(rs), r = rs{q}; else, r = rs(q); end
            if abs(r.t - tev(j)) < 1e-6
                vals(j,:) = reshape(r.e_after,1,6);
                hit = true;
                break
            end
        end
        if ~hit
            error('docking_simple_sim:json','sim_resets.json: run %d has no reset at t = %g',k,tev(j));
        end
    end
end
if ~found
    error('docking_simple_sim:json','sim_resets.json has no run with k = %d',k);
end
end

% ------------------------------ END OF CODE ------------------------------
