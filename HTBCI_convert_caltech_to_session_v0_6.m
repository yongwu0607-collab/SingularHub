function sessionDir = HTBCI_convert_caltech_to_session_v0_6(matFile, outputRoot, varargin)
% Convert Caltech rt_fUS_BMI .mat into Hantong standard HTBCI session package.
%
% Core rule:
%   dop(:,:,k) is the primary frame.
%   timestamps(k) is the primary clock.
%   behavior events define task phase.
%   state_num(k) is auxiliary QC only.
%   decode window = last 3 fUS frames before target_acquire.
%
% Usage:
%   sessionDir = HTBCI_convert_caltech_to_session_v0_6( ...
%      'E:\BCI trial\rt_fUS_data_S1_R1.mat', ...
%      'E:\BCI trial\HTBCI_sessions');
%
% Optional:
%   'SaveFrames', true/false, default true
%   'AnimalId', 'CaltechMonkey'
%   'TaskType', 'memory_guided_saccade'
%   'PixelSizeMM', [0.1 0.1]
%   'CopyRawMat', false

if nargin < 1 || isempty(matFile)
    [fn, fp] = uigetfile({'*.mat','MAT files (*.mat)'}, 'Select rt_fUS_data file');
    if isequal(fn,0), return; end
    matFile = fullfile(fp, fn);
end
if nargin < 2 || isempty(outputRoot)
    outputRoot = fullfile(fileparts(matFile), 'HTBCI_sessions');
end

p = inputParser;
addParameter(p,'SaveFrames',true);
addParameter(p,'AnimalId','CaltechMonkey');
addParameter(p,'TaskType','memory_guided_saccade');
addParameter(p,'PixelSizeMM',[0.1 0.1]);
addParameter(p,'CopyRawMat',false);
parse(p,varargin{:});
opt = p.Results;

if ~isfile(matFile), error('File not found: %s', matFile); end
if ~exist(outputRoot,'dir'), mkdir(outputRoot); end

fprintf('[HTBCI] Loading %s\n', matFile);
S = load(matFile);
must = {'dop','timestamps','behavior'};
for i = 1:numel(must)
    if ~isfield(S,must{i}), error('Missing variable: %s', must{i}); end
end

dop = S.dop;
nFrames = size(dop,3);
zPix = size(dop,1);
xPix = size(dop,2);

timestamps_raw = fitVec(double(S.timestamps(:)), nFrames);
frame_num = fitVec(getVec(S,'frame_num',nFrames,(1:nFrames)'), nFrames);
state_num = fitVec(getVec(S,'state_num',nFrames,NaN(nFrames,1)), nFrames);
actual_labels = fitVec(getVec(S,'actual_labels',nFrames,NaN(nFrames,1)), nFrames);
predicted_labels = fitVec(getVec(S,'predicted_labels',nFrames,NaN(nFrames,1)), nFrames);
memory_length = fitVec(getVec(S,'memory_length',nFrames,NaN(nFrames,1)), nFrames);

sessionVal = getScalar(S,'session',NaN);
runVal = getScalar(S,'run',NaN);
if isfinite(sessionVal), sStr = sprintf('S%d', round(sessionVal)); else, sStr = 'Sx'; end
if isfinite(runVal), rStr = sprintf('R%d', round(runVal)); else, rStr = 'Ry'; end

[behavior_clean, timestamps_rel, timingReport] = cleanBehaviorAndTimestamps(S.behavior, timestamps_raw);
trialTable = buildTrialTable(behavior_clean);
nTrials = numel(trialTable);
nTargets = inferNTargets(S.behavior, actual_labels);

sessionId = sprintf('HTBCI_Caltech_%s_%s_%s', sStr, rStr, datestr(now,'yyyymmdd_HHMMSS'));
sessionDir = fullfile(outputRoot, sessionId);
subDirs = {'00_manifest','01_behavior','02_fusi_raw','03_fusi_processed','04_decoder','05_communication','06_replay','07_report','99_docs'};
for i = 1:numel(subDirs), mkdir(fullfile(sessionDir,subDirs{i})); end
fprintf('[HTBCI] Session package: %s\n', sessionDir);

logFile = fullfile(sessionDir,'07_report','conversion_log.txt');
writeText(logFile, sprintf('[HTBCI] Conversion started: %s\nSource: %s\nSessionDir: %s\n', datestr(now), matFile, sessionDir));

% ---------------- frame_metadata.csv ----------------
frameTbl = table();
frameTbl.session_id = repmat(string(sessionId), nFrames, 1);
frameTbl.stream_index = (1:nFrames)';
frameTbl.frame_id = frame_num(:);
frameTbl.frame_timestamp_raw = timestamps_raw(:);
frameTbl.frame_timestamp_rel = timestamps_rel(:);
frameTbl.state_num = state_num(:);
frameTbl.phase_by_state_num = arrayfun(@(x)string(stateText(x)), state_num(:));
frameTbl.actual_label = actual_labels(:);
frameTbl.predicted_label_original = predicted_labels(:);
frameTbl.memory_length = memory_length(:);
frameTbl.image_type = repmat("processed_fUS_power_doppler", nFrames, 1);
frameTbl.image_shape_z = repmat(zPix, nFrames, 1);
frameTbl.image_shape_x = repmat(xPix, nFrames, 1);
frameTbl.pixel_size_z_mm = repmat(opt.PixelSizeMM(1), nFrames, 1);
frameTbl.pixel_size_x_mm = repmat(opt.PixelSizeMM(2), nFrames, 1);
frameTbl.acquisition_status = repmat("valid", nFrames, 1);

% ---------------- trial_events.csv ----------------
trialTbl = table();
if nTrials > 0
    trialTbl.session_id = repmat(string(sessionId), nTrials, 1);
    trialTbl.trial_idx = (1:nTrials)';
    % Use forceCol() for all trial-level vectors. MATLAB struct orientation may
    % be row or column depending on how behavior was loaded; assigning a row
    % vector into an existing table causes a height mismatch.
    trialTbl.trial_id = forceCol([trialTable.trialID]);
    trialTbl.trialstart = forceCol([trialTable.trialstart]);
    trialTbl.initialfixation = forceCol([trialTable.initialfixation]);
    trialTbl.fixationhold = forceCol([trialTable.fixationhold]);
    trialTbl.cue = forceCol([trialTable.cue]);
    trialTbl.memory = forceCol([trialTable.memory]);
    trialTbl.target_acquire = forceCol([trialTable.target_acquire]);
    trialTbl.target_hold = forceCol([trialTable.target_hold]);
    trialTbl.reward = forceCol([trialTable.reward]);
    trialTbl.iti = forceCol([trialTable.iti]);
    trialTbl.target_x = forceCol(arrayfun(@(x)x.targetPos(1), trialTable));
    trialTbl.target_y = forceCol(arrayfun(@(x)x.targetPos(2), trialTable));
    trialTbl.success = forceCol([trialTable.success]);
    trialTbl.fixation_duration = trialTbl.cue - trialTbl.trialstart;
    trialTbl.cue_duration = trialTbl.memory - trialTbl.cue;
    trialTbl.memory_duration = trialTbl.target_acquire - trialTbl.memory;
    trialTbl.movement_duration = trialTbl.target_hold - trialTbl.target_acquire;
    trialTbl.hold_duration = trialTbl.reward - trialTbl.target_hold;
end

% ---------------- decode_windows.csv ----------------
decodeTbl = makeDecodeWindows(trialTable, timestamps_rel, actual_labels, predicted_labels, state_num, nFrames);

% Assign frame -> trial/phase and decoder flag
frameTrialIdx = NaN(nFrames,1); frameTrialId = NaN(nFrames,1);
phaseByBehavior = strings(nFrames,1); inDecoder = false(nFrames,1);
if nTrials > 0
    starts = [trialTable.trialstart]';
    for k = 1:nFrames
        t = timestamps_rel(k);
        idx = find(starts <= t, 1, 'last');
        if isempty(idx)
            phaseByBehavior(k) = "before_first_trial";
        else
            tr = trialTable(idx);
            phaseByBehavior(k) = string(inferPhase(t, tr));
            frameTrialIdx(k) = idx;
            frameTrialId(k) = tr.trialID;
        end
    end
    for j = 1:height(decodeTbl)
        fs = [decodeTbl.decode_frame_1(j), decodeTbl.decode_frame_2(j), decodeTbl.decode_frame_3(j)];
        fs = fs(isfinite(fs) & fs>=1 & fs<=nFrames);
        inDecoder(fs) = true;
    end
else
    phaseByBehavior(:) = "no_behavior";
end
frameTbl.behavior_trial_idx = frameTrialIdx;
frameTbl.trial_id = frameTrialId;
frameTbl.phase_by_behavior = phaseByBehavior;
frameTbl.in_decoder_window = inDecoder;

writetable(frameTbl, fullfile(sessionDir,'03_fusi_processed','frame_metadata.csv'));
appendText(logFile, '[HTBCI] Wrote frame_metadata.csv\n');
writetable(trialTbl, fullfile(sessionDir,'01_behavior','trial_events.csv'));
appendText(logFile, '[HTBCI] Wrote trial_events.csv\n');
writetable(decodeTbl, fullfile(sessionDir,'01_behavior','decode_windows.csv'));
appendText(logFile, '[HTBCI] Wrote decode_windows.csv\n');

% Save raw pointer and frames
writeText(fullfile(sessionDir,'02_fusi_raw','raw_file_pointer.txt'), sprintf('Original file:\n%s\n', matFile));
if opt.CopyRawMat
    copyfile(matFile, fullfile(sessionDir,'02_fusi_raw',[sessionId '_raw.mat']));
end
if opt.SaveFrames
    fusi_frames = dop; %#ok<NASGU>
    save(fullfile(sessionDir,'03_fusi_processed','fusi_frames.mat'), 'fusi_frames', '-v7.3');
end
if isfield(S,'neurovascular_map')
    neurovascular_map = S.neurovascular_map; %#ok<NASGU>
    save(fullfile(sessionDir,'03_fusi_processed','neurovascular_map.mat'), 'neurovascular_map', '-v7.3');
end

% Manifest
manifest = struct();
manifest.session_id = sessionId;
manifest.data_format_version = 'HTBCI_session_v0.1_converter_v0.6';
manifest.source = 'Caltech public rt_fUS_BMI';
manifest.source_mat_file = matFile;
manifest.created_at = datestr(now,'yyyy-mm-dd HH:MM:SS');
manifest.animal_id = opt.AnimalId;
manifest.task_type = opt.TaskType;
manifest.session = sessionVal;
manifest.run = runVal;
manifest.n_frames = nFrames;
manifest.n_trials = nTrials;
manifest.n_targets_inferred = nTargets;
manifest.image_shape = [zPix xPix];
manifest.pixel_size_mm = opt.PixelSizeMM;
manifest.frame_rate_hz_estimated = estimateFrameRate(timestamps_rel);
manifest.timestamp_source = 'Caltech timestamps cleaned to relative seconds';
manifest.phase_source = 'behavior event boundaries';
manifest.state_num_usage = 'auxiliary QC only';
manifest.decoder_window_rule = 'last 3 fUS frames with timestamp <= target_acquire';
manifest.files = struct( ...
    'frame_metadata','03_fusi_processed/frame_metadata.csv', ...
    'trial_events','01_behavior/trial_events.csv', ...
    'decode_windows','01_behavior/decode_windows.csv', ...
    'fusi_frames','03_fusi_processed/fusi_frames.mat', ...
    'neurovascular_map','03_fusi_processed/neurovascular_map.mat', ...
    'alignment_qc_report','07_report/alignment_qc_report.md');
writeJson(fullfile(sessionDir,'00_manifest','session_manifest.json'), manifest);
appendText(logFile, '[HTBCI] Wrote session_manifest.json\n');

% Replay config
replay = struct();
replay.session_id = sessionId;
replay.frame_metadata = '../03_fusi_processed/frame_metadata.csv';
replay.trial_events = '../01_behavior/trial_events.csv';
replay.decode_windows = '../01_behavior/decode_windows.csv';
replay.fusi_frames = '../03_fusi_processed/fusi_frames.mat';
replay.timing_rule = 'dop frame timestamp drives task screen reconstruction';
replay.phase_source = 'behavior events';
replay.decoder_window_rule = 'target_acquire previous 3 fUS frames';
replay.no_decoder_in_this_package = true;
writeJson(fullfile(sessionDir,'06_replay','replay_config.json'), replay);
appendText(logFile, '[HTBCI] Wrote replay_config.json\n');

% QC report and README
qcReportFile = fullfile(sessionDir,'07_report','alignment_qc_report.md');
try
    qcText = buildQcReport(sessionId, matFile, S, nFrames, timestamps_raw, timestamps_rel, ...
        frame_num, actual_labels, predicted_labels, trialTbl, decodeTbl, timingReport, nTargets);
catch ME
    qcText = buildFallbackQcReport(sessionId, matFile, ME);
end
writeText(qcReportFile, qcText);
fprintf('[HTBCI] QC report written: %s\n', qcReportFile);

readmeFile = fullfile(sessionDir,'99_docs','README_session_package.md');
writeText(readmeFile, buildReadme(sessionId));

writeText(logFile, sprintf('[HTBCI] Conversion completed: %s\nQC report: %s\n', datestr(now), qcReportFile));

fprintf('\n[HTBCI] Conversion complete.\n%s\n', sessionDir);
end

% =========================================================================
% Helpers
% =========================================================================

function v = getVec(S,name,n,default)
if isfield(S,name), v = double(S.(name)(:)); else, v = default(:); end
v = fitVec(v,n);
end

function v = fitVec(v,n)
v = v(:);
if numel(v)<n, v(end+1:n,1)=NaN; elseif numel(v)>n, v=v(1:n); end
end

function v = forceCol(v)
% Force numeric/string/logical vectors to table-compatible column vectors.
v = v(:);
end

function x = getScalar(S,name,default)
if isfield(S,name) && isnumeric(S.(name)) && ~isempty(S.(name)), x=double(S.(name)(1)); else, x=default; end
end

function [behaviorClean,tClean,report] = cleanBehaviorAndTimestamps(behaviorRaw,timestamps)
behaviorClean = behaviorRaw;
eventNames = {'trialstart','initialfixation','fixationhold','cue','memory','target_acquire','target_hold','reward','iti'};
allTimes = timestamps(isfinite(timestamps)); nParsed=0; nMiss=0;
if isstruct(behaviorRaw)
    for i=1:numel(behaviorRaw)
        for e=1:numel(eventNames)
            val = getBehaviorField(behaviorRaw(i), eventNames{e});
            if isfinite(val), allTimes(end+1,1)=val; nParsed=nParsed+1; else, nMiss=nMiss+1; end %#ok<AGROW>
        end
    end
end
if isempty(allTimes), minTime=0; else, minTime=min(allTimes); end
tClean = timestamps(:)-minTime;
if isstruct(behaviorClean)
    for i=1:numel(behaviorClean)
        for e=1:numel(eventNames)
            fn = findField(behaviorClean(i), aliases(eventNames{e}));
            if ~isempty(fn)
                val = parseNumOrTime(behaviorClean(i).(fn));
                if isfinite(val), behaviorClean(i).(fn) = val-minTime; end
            end
        end
    end
end
report = struct('minTime',minTime,'nParsedEvents',nParsed,'nMissingEvents',nMiss);
end

function tbl = buildTrialTable(behavior)
tbl = struct([]);
if ~isstruct(behavior), return; end
for i=1:numel(behavior)
    b=behavior(i);
    r.index=i;
    r.trialID=getBehaviorField(b,'trialID'); if ~isfinite(r.trialID), r.trialID=i; end
    r.trialstart=getBehaviorField(b,'trialstart');
    r.initialfixation=getBehaviorField(b,'initialfixation');
    r.fixationhold=getBehaviorField(b,'fixationhold');
    r.cue=getBehaviorField(b,'cue');
    r.memory=getBehaviorField(b,'memory');
    r.target_acquire=getBehaviorField(b,'target_acquire');
    r.target_hold=getBehaviorField(b,'target_hold');
    r.reward=getBehaviorField(b,'reward');
    r.iti=getBehaviorField(b,'iti');
    r.success=getBehaviorField(b,'success');
    r.targetPos=getTargetPos(b);
    tbl=[tbl; r]; %#ok<AGROW>
end
if ~isempty(tbl)
    starts=[tbl.trialstart]';
    if any(isfinite(starts)), [~,ord]=sort(starts); else, [~,ord]=sort([tbl.trialID]'); end
    tbl=tbl(ord);
end
end

function decodeTbl = makeDecodeWindows(trialTable,tRel,actualLabels,predictedLabels,stateNum,nFrames)
% Enhanced diagnostic decode-window table.
% Rule: decoder window = last 3 fUS frames with timestamp <= target_acquire.
% V0.6 adds detailed diagnostics so invalid windows can be separated into:
%   - target_acquire missing
%   - less than 3 frames before target_acquire
%   - actual label missing
%   - actual labels inconsistent
%   - trial failed / non-success
% The converter still writes all trials; downstream decoder should select
% window_valid == true and trial_success == 1 by default.

n = numel(trialTable);
if n==0
    decodeTbl=table();
    return;
end

trial_idx = (1:n)';
trial_id = NaN(n,1);
trial_success = NaN(n,1);
target_acquire = NaN(n,1);

d1 = NaN(n,1); d2 = NaN(n,1); d3 = NaN(n,1);
t1 = NaN(n,1); t2 = NaN(n,1); t3 = NaN(n,1);
actual1 = NaN(n,1); actual2 = NaN(n,1); actual3 = NaN(n,1);
pred1 = NaN(n,1); pred2 = NaN(n,1); pred3 = NaN(n,1);
state1 = NaN(n,1); state2 = NaN(n,1); state3 = NaN(n,1);
phase1 = strings(n,1); phase2 = strings(n,1); phase3 = strings(n,1);

n_frames_before_target_acquire = NaN(n,1);
unique_actual_label_count = NaN(n,1);
actual_label_consistency = false(n,1);
window_valid = false(n,1);
window_valid_success_only = false(n,1);
invalid_reason = strings(n,1);
invalid_reason_detail = strings(n,1);
decode_labels = strings(n,1);
decode_phases = strings(n,1);
decode_states = strings(n,1);

for j=1:n
    tr = trialTable(j);
    trial_id(j) = tr.trialID;
    trial_success(j) = tr.success;
    target_acquire(j) = tr.target_acquire;

    if ~isfinite(target_acquire(j))
        invalid_reason(j) = "target_acquire_missing";
        invalid_reason_detail(j) = "behavior target_acquire event is missing or could not be parsed";
        continue;
    end

    allBefore = find(tRel(:) <= target_acquire(j));
    n_frames_before_target_acquire(j) = numel(allBefore);
    fs = allBefore(max(1,numel(allBefore)-2):end);

    if numel(fs)>=1, d1(j)=fs(1); end
    if numel(fs)>=2, d2(j)=fs(2); end
    if numel(fs)>=3, d3(j)=fs(3); end

    fs = fs(fs>=1 & fs<=nFrames);
    if numel(fs) < 3
        invalid_reason(j) = "less_than_3_frames_before_target_acquire";
        invalid_reason_detail(j) = sprintf("only %d frame(s) found before target_acquire", numel(fs));
        continue;
    end

    % Fill per-frame diagnostic fields.
    idxs = [d1(j), d2(j), d3(j)];
    valsT = NaN(1,3); valsA = NaN(1,3); valsP = NaN(1,3); valsS = NaN(1,3);
    valsPhase = strings(1,3);
    for q=1:3
        kk = idxs(q);
        if isfinite(kk) && kk>=1 && kk<=nFrames
            valsT(q) = tRel(kk);
            valsA(q) = actualLabels(kk);
            valsP(q) = predictedLabels(kk);
            valsS(q) = stateNum(kk);
            valsPhase(q) = string(inferPhase(tRel(kk), tr));
        end
    end
    t1(j)=valsT(1); t2(j)=valsT(2); t3(j)=valsT(3);
    actual1(j)=valsA(1); actual2(j)=valsA(2); actual3(j)=valsA(3);
    pred1(j)=valsP(1); pred2(j)=valsP(2); pred3(j)=valsP(3);
    state1(j)=valsS(1); state2(j)=valsS(2); state3(j)=valsS(3);
    phase1(j)=valsPhase(1); phase2(j)=valsPhase(2); phase3(j)=valsPhase(3);

    labs = valsA(isfinite(valsA));
    decode_labels(j) = joinNumList(valsA);
    decode_states(j) = joinNumList(valsS);
    decode_phases(j) = strjoin(cellstr(valsPhase), "|");

    if isempty(labs)
        invalid_reason(j) = "actual_labels_all_nan";
        invalid_reason_detail(j) = "all 3 decoder-window actual labels are NaN";
        continue;
    end

    uniqueLabs = unique(labs);
    unique_actual_label_count(j) = numel(uniqueLabs);

    if numel(uniqueLabs) > 1
        invalid_reason(j) = "actual_labels_inconsistent";
        invalid_reason_detail(j) = sprintf("decoder-window actual labels = %s", joinNumList(valsA));
        continue;
    end

    actual_label_consistency(j) = true;
    window_valid(j) = true;

    if isfinite(trial_success(j)) && trial_success(j) == 1
        window_valid_success_only(j) = true;
    elseif ~isfinite(trial_success(j))
        % Do not automatically reject unknown success in raw diagnostic table.
        window_valid_success_only(j) = false;
        invalid_reason_detail(j) = "window itself is valid, but trial_success is NaN; decoder training should usually exclude it";
    else
        window_valid_success_only(j) = false;
        invalid_reason_detail(j) = "window itself is valid, but trial_success is not 1; decoder training should exclude it";
    end
end

decodeTbl = table( ...
    trial_idx, trial_id, trial_success, target_acquire, ...
    n_frames_before_target_acquire, ...
    d1, d2, d3, t1, t2, t3, ...
    actual1, actual2, actual3, pred1, pred2, pred3, state1, state2, state3, ...
    phase1, phase2, phase3, ...
    decode_labels, decode_states, decode_phases, ...
    unique_actual_label_count, actual_label_consistency, ...
    window_valid, window_valid_success_only, invalid_reason, invalid_reason_detail, ...
    'VariableNames', { ...
    'trial_idx','trial_id','trial_success','target_acquire', ...
    'n_frames_before_target_acquire', ...
    'decode_frame_1','decode_frame_2','decode_frame_3', ...
    'timestamp_1','timestamp_2','timestamp_3', ...
    'actual_label_1','actual_label_2','actual_label_3', ...
    'predicted_label_1','predicted_label_2','predicted_label_3', ...
    'state_num_1','state_num_2','state_num_3', ...
    'phase_of_decode_frame_1','phase_of_decode_frame_2','phase_of_decode_frame_3', ...
    'decode_labels','decode_states','decode_phases', ...
    'unique_actual_label_count','actual_label_consistency', ...
    'window_valid','window_valid_success_only','invalid_reason','invalid_reason_detail' ...
    });
end

function s = joinNumList(v)
parts = strings(1,numel(v));
for ii=1:numel(v)
    if isfinite(v(ii))
        if abs(v(ii)-round(v(ii))) < 1e-9
            parts(ii) = string(sprintf('%d', round(v(ii))));
        else
            parts(ii) = string(sprintf('%.6g', v(ii)));
        end
    else
        parts(ii) = "NaN";
    end
end
s = strjoin(cellstr(parts), "|");
end

function phase = inferPhase(t,tr)
ts=tr.trialstart; cue=tr.cue; mem=tr.memory; ta=tr.target_acquire; th=tr.target_hold; rw=tr.reward;
if ~isfinite(cue), cue=ts+5.0; end
if ~isfinite(mem), mem=cue+0.4; end
if ~isfinite(ta), ta=mem+5.0; end
if ~isfinite(th), th=ta+0.5; end
if ~isfinite(rw), rw=th+1.5; end
if ~isfinite(ts), phase="unknown_no_trialstart";
elseif t<ts, phase="before_trial";
elseif t<cue, phase="Fixation";
elseif t<mem, phase="Cue";
elseif t<ta, phase="Memory";
elseif t<th, phase="Movement";
elseif t<rw, phase="Hold";
else, phase="ITI";
end
end

function val = getBehaviorField(b,name)
val=NaN; fn=findField(b,aliases(name)); if ~isempty(fn), val=parseNumOrTime(b.(fn)); end
end

function a = aliases(name)
switch lower(name)
    case 'trialid', a={'trialID','trial_id','trial','trialNum','trialNumber'};
    case 'trialstart', a={'trialstart','trial_start','trialStart','start','start_time'};
    case 'initialfixation', a={'initialfixation','initial_fixation','initialFixation'};
    case 'fixationhold', a={'fixationhold','fixation_hold','fixationHold'};
    case 'cue', a={'cue','cue_onset','cueOnset','cue_time'};
    case 'memory', a={'memory','memory_onset','memoryOnset','memory_time'};
    case 'target_acquire', a={'target_acquire','targetAcquire','targetacquire','target_acquisition','targetAquire','target_aquire'};
    case 'target_hold', a={'target_hold','targetHold','targethold'};
    case 'reward', a={'reward','reward_time','rewardTime'};
    case 'iti', a={'iti','ITI','intertrial','inter_trial_interval'};
    case 'success', a={'success','successful','trial_success','result','correct'};
    otherwise, a={name};
end
end

function fn=findField(s,a)
fn=''; if ~isstruct(s), return; end
f=fieldnames(s);
for i=1:numel(a), hit=strcmp(f,a{i}); if any(hit), fn=f{find(hit,1)}; return; end, end
for i=1:numel(a), hit=strcmpi(f,a{i}); if any(hit), fn=f{find(hit,1)}; return; end, end
end

function x=parseNumOrTime(v)
x=NaN;
try
    if isnumeric(v) || islogical(v)
        vv=double(v(:)); if ~isempty(vv), x=vv(1); end
    elseif iscell(v) && ~isempty(v)
        x=parseNumOrTime(v{1});
    elseif ischar(v) || isstring(v)
        s=strtrim(char(v)); if isempty(s), return; end
        tmp=str2double(strrep(s,',','.')); if isfinite(tmp), x=tmp; return; end
        neg=false; if startsWith(s,'-'), neg=true; s=s(2:end); end
        s=strrep(s,',','.');
        p=split(string(s),':');
        if numel(p)>=3
            hh=str2double(p(1)); mm=str2double(p(2)); ss=str2double(p(3));
            if isfinite(hh)&&isfinite(mm)&&isfinite(ss)
                x=hh*3600+mm*60+ss; if neg, x=-x; end
            end
        end
    end
catch
    x=NaN;
end
end

function pos=getTargetPos(b)
pos=[NaN NaN]; fn=findField(b,{'targetPos','target_pos','targetPosition','target_position','cuePos','cue_pos'});
if isempty(fn), return; end
try
    v=b.(fn); if iscell(v), v=v{1}; end
    v=double(v(:))';
    if numel(v)>=2, pos=normPos(v(1:2)); end
catch
end
end

function pos=normPos(v)
x=double(v(1)); y=double(v(2)); pos=[NaN NaN];
if ~isfinite(x)||~isfinite(y), return; end
r=max(abs([x y])); if r>1, x=x/r*0.65; y=y/r*0.65; end
if hypot(x,y)>=0.05, pos=[x y]; end
end

function n=inferNTargets(behavior,labels)
vals=unique(labels(isfinite(labels))); vals=vals(vals>0);
if ~isempty(vals), n=numel(vals); else, n=NaN; end
if (~isfinite(n)||n<2)&&isstruct(behavior)
    pts=[];
    for i=1:numel(behavior)
        p=getTargetPos(behavior(i)); if all(isfinite(p)), pts(end+1,:)=round(p,3); end %#ok<AGROW>
    end
    if ~isempty(pts), n=size(unique(pts,'rows'),1); end
end
if ~isfinite(n)||n<2, n=2; elseif n>8, n=8; end
end

function fr=estimateFrameRate(t)
d=diff(t(:)); d=d(isfinite(d)&d>0&d<5);
if isempty(d), fr=NaN; else, fr=1/median(d); end
end

function s=stateText(x)
if ~isfinite(x), s="Unknown"; else, s="State"+string(round(x)); end
end

function writeJson(fp,s)
% Robust JSON writer.
% Some MATLAB versions do not support jsonencode(...,'PrettyPrint',true).
try
    txt = jsonencode(s,'PrettyPrint',true);
catch
    txt = jsonencode(s);
end
writeText(fp,txt);
end

function writeText(fp,txt)
fid=fopen(fp,'w'); if fid<0, error('Cannot write: %s',fp); end
c=onCleanup(@()fclose(fid)); fprintf(fid,'%s',txt);
end

function appendText(fp,txt)
fid=fopen(fp,'a'); 
if fid<0
    warning('Cannot append log file: %s', fp);
    return;
end
c=onCleanup(@()fclose(fid)); 
fprintf(fid,'%s',txt);
end

function report=buildQcReport(sessionId,matFile,S,nFrames,tRaw,tRel,frameNum,actual,pred,trialTbl,decodeTbl,timing,nTargets)
lines={};
lines{end+1}="# HTBCI Alignment QC Report";
lines{end+1}="";
lines{end+1}=sprintf("- session_id: `%s`",sessionId);
lines{end+1}=sprintf("- source_mat_file: `%s`",matFile);
lines{end+1}=sprintf("- dop size: `%s`",mat2str(size(S.dop)));
lines{end+1}=sprintf("- nFrames: %d",nFrames);
lines{end+1}=sprintf("- nTrials: %d",height(trialTbl));
lines{end+1}=sprintf("- nTargets inferred: %d",nTargets);
lines{end+1}=sprintf("- frame rate estimated: %.4f Hz",estimateFrameRate(tRel));
lines{end+1}=sprintf("- timing minTime: %.6f",timing.minTime);
lines{end+1}=sprintf("- parsed behavior events: %d",timing.nParsedEvents);
lines{end+1}=sprintf("- missing/unparsed behavior events: %d",timing.nMissingEvents);
lines{end+1}="";
lines{end+1}="## Core timing rule";
lines{end+1}="- `dop(:,:,k)` is the primary fUS frame.";
lines{end+1}="- `timestamps(k)` is the primary frame clock.";
lines{end+1}="- `behavior` trial events define task phase boundaries.";
lines{end+1}="- `state_num(k)` is auxiliary QC only.";
lines{end+1}="- decode window = last 3 fUS frames before `target_acquire`.";
lines{end+1}="";
lines{end+1}="## QC checks";
lines{end+1}=qc("dop third dimension equals timestamps length",size(S.dop,3)==numel(tRaw),sprintf("size(dop,3)=%d length(timestamps)=%d",size(S.dop,3),numel(tRaw)));
d=diff(tRel); lines{end+1}=qc("timestamps monotonic after alignment",all(d(isfinite(d))>=0),"");
df=diff(frameNum); df=df(isfinite(df)); lines{end+1}=qc("frame_num positive progression",isempty(df)||median(df)>0,sprintf("median diff=%.4g",med(df)));
lines{end+1}=qc("behavior trial events parsed",height(trialTbl)>0 && any(isfinite(trialTbl.trialstart)),sprintf("trial rows=%d",height(trialTbl)));
if isempty(decodeTbl)
    vr=0; svr=0; successValidRate=0; nSuccess=0;
else
    vr=mean(decodeTbl.window_valid);
    if ismember('window_valid_success_only', decodeTbl.Properties.VariableNames)
        svr=mean(decodeTbl.window_valid_success_only);
    else
        svr=NaN;
    end
    if ismember('trial_success', decodeTbl.Properties.VariableNames)
        successMask = decodeTbl.trial_success == 1;
        nSuccess = sum(successMask);
        if nSuccess > 0
            successValidRate = mean(decodeTbl.window_valid(successMask));
        else
            successValidRate = NaN;
        end
    else
        nSuccess = NaN; successValidRate = NaN;
    end
end
lines{end+1}=qc("decoder windows valid across all trials",vr>0.5,sprintf("all-trial valid rate=%.1f%%",100*vr));
lines{end+1}=qc("decoder windows valid among successful trials",successValidRate>0.5,sprintf("successful-trial valid rate=%.1f%%, n_success=%d",100*successValidRate,nSuccess));
lines{end+1}=qc("decoder windows valid and successful",svr>0.3,sprintf("window_valid_success_only rate=%.1f%%",100*svr));
lines{end+1}=qc("actual labels present",mean(isfinite(actual))>0.1,sprintf("finite rate=%.1f%%",100*mean(isfinite(actual))));
lines{end+1}=qc("predicted labels present",mean(isfinite(pred))>0,sprintf("finite rate=%.1f%%",100*mean(isfinite(pred))));

lines{end+1}="";
lines{end+1}="## Decode-window invalid reason breakdown";
if ~isempty(decodeTbl) && ismember('invalid_reason', decodeTbl.Properties.VariableNames)
    reasons = string(decodeTbl.invalid_reason);
    reasons(reasons=="") = "valid";
    u = unique(reasons);
    for rr = 1:numel(u)
        cnt = sum(reasons == u(rr));
        lines{end+1}=sprintf("- %s: %d / %d (%.1f%%)", char(u(rr)), cnt, height(decodeTbl), 100*cnt/height(decodeTbl));
    end
else
    lines{end+1}="- decodeTbl is empty or missing invalid_reason.";
end
lines{end+1}="";
lines{end+1}="## Phase duration spot check";
if height(trialTbl)>0
    lines{end+1}=sprintf("- fixation median: %.3f s",med(trialTbl.cue-trialTbl.trialstart));
    lines{end+1}=sprintf("- cue median: %.3f s",med(trialTbl.memory-trialTbl.cue));
    lines{end+1}=sprintf("- memory median: %.3f s",med(trialTbl.target_acquire-trialTbl.memory));
    lines{end+1}=sprintf("- movement median: %.3f s",med(trialTbl.target_hold-trialTbl.target_acquire));
    lines{end+1}=sprintf("- hold median: %.3f s",med(trialTbl.reward-trialTbl.target_hold));
end
report = joinLines(lines);
end

function s=qc(name,ok,detail)
if ok, mark="PASS"; else, mark="FAIL"; end
if strlength(string(detail))>0, s=sprintf("- **%s**: %s — %s",mark,name,detail);
else, s=sprintf("- **%s**: %s",mark,name); end
end

function m=med(v)
v=v(isfinite(v)); if isempty(v), m=NaN; else, m=median(v); end
end

function report = buildFallbackQcReport(sessionId, matFile, ME)
lines = {};
lines{end+1} = "# HTBCI Alignment QC Report";
lines{end+1} = "";
lines{end+1} = "## Fallback report";
lines{end+1} = "";
lines{end+1} = "The converter created the session package, but the standard QC report builder failed.";
lines{end+1} = "";
lines{end+1} = sprintf("- session_id: `%s`", sessionId);
lines{end+1} = sprintf("- source_mat_file: `%s`", matFile);
lines{end+1} = sprintf("- error_message: `%s`", ME.message);
lines{end+1} = "";
lines{end+1} = "Please inspect:";
lines{end+1} = "- `01_behavior/trial_events.csv`";
lines{end+1} = "- `01_behavior/decode_windows.csv`";
lines{end+1} = "- `03_fusi_processed/frame_metadata.csv`";
report = joinLines(lines);
end

function txt = joinLines(lines)
% Robust line joiner compatible with older MATLAB versions.
% strjoin may fail if the cell contains MATLAB string scalars; convert every
% element to char first.
if isempty(lines)
    txt = '';
    return;
end
for ii = 1:numel(lines)
    if isstring(lines{ii})
        lines{ii} = char(lines{ii});
    elseif isnumeric(lines{ii})
        lines{ii} = num2str(lines{ii});
    elseif ~ischar(lines{ii})
        try
            lines{ii} = char(string(lines{ii}));
        catch
            lines{ii} = '<unprintable>';
        end
    end
end
txt = sprintf('%s\n', lines{:});
if ~isempty(txt)
    txt = txt(1:end-1);
end
end

function txt=buildReadme(sessionId)
txt = sprintf(['# HTBCI Standard Session Package\n\nSession ID: `%s`\n\n' ...
'## Structure\n\n```text\n00_manifest/session_manifest.json\n01_behavior/trial_events.csv\n01_behavior/decode_windows.csv\n02_fusi_raw/raw_file_pointer.txt\n03_fusi_processed/frame_metadata.csv\n03_fusi_processed/fusi_frames.mat\n06_replay/replay_config.json\n07_report/alignment_qc_report.md\n```\n\n' ...
'## Timing rule\n\n- `dop(:,:,k)` is the main frame.\n- `timestamps(k)` is the main clock.\n- `behavior` events define task phase.\n- `state_num` is auxiliary QC.\n- Decode window is the last 3 fUS frames before `target_acquire`.\n'], sessionId);
end
