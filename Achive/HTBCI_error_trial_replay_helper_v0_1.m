function results = HTBCI_error_trial_replay_helper_v0_1(sessionDir, varargin)
% HTBCI_error_trial_replay_helper_v0_1
% -------------------------------------------------------------------------
% Error-trial replay helper for Hantong HTBCI standard session package.
%
% Purpose:
%   Read decoder error_trials.csv and generate an error-review checklist
%   that can be used together with HTBCI_replay_session_viewer_v0_2.m.
%
% This helper DOES NOT modify decoder results. It helps answer:
%   - Which trials were decoded incorrectly?
%   - Which decode frames should be inspected in Replay Viewer?
%   - Are errors concentrated in one actual/predicted class?
%   - Are errors associated with low confidence?
%   - What exact MATLAB jump commands should be used?
%
% Input:
%   sessionDir/
%       04_decoder/pca_lda_v0_2_2/error_trials.csv
%       04_decoder/pca_lda_v0_2_2/predictions.csv
%       01_behavior/decode_windows.csv
%       01_behavior/trial_events.csv
%       03_fusi_processed/frame_metadata.csv
%
% Output:
%   04_decoder/pca_lda_v0_2_2/error_review/
%       error_review_checklist.csv
%       error_review_summary.json
%       error_review_report.md
%       error_review_notes_template.csv
%       replay_jump_commands.m
%
% Usage:
%   results = HTBCI_error_trial_replay_helper_v0_1( ...
%       'E:\singularHub\HTBCI_sessions\HTBCI_Caltech_S1_R1_20260515_135613');
%
% Optional name-value:
%   'DecoderSubdir'       'pca_lda_v0_2_2'
%   'ViewerFunction'      'HTBCI_replay_session_viewer_v0_2'
%   'TopN'                50
%   'SortBy'              'confidence_asc' | 'trial_id' | 'decode_frame'
%
% Version: V0.1

if nargin < 1 || isempty(sessionDir)
    sessionDir = uigetdir(pwd, 'Select HTBCI standard session folder');
    if isequal(sessionDir,0), return; end
end
if ~isfolder(sessionDir)
    error('Session folder not found: %s', sessionDir);
end

p = inputParser;
addParameter(p,'DecoderSubdir','pca_lda_v0_2_2',@(x)ischar(x)||isstring(x));
addParameter(p,'ViewerFunction','HTBCI_replay_session_viewer_v0_2',@(x)ischar(x)||isstring(x));
addParameter(p,'TopN',50,@(x)isnumeric(x)&&isscalar(x)&&x>=1);
addParameter(p,'SortBy','confidence_asc',@(x)ischar(x)||isstring(x));
parse(p,varargin{:});
opt = p.Results;
opt.DecoderSubdir = char(opt.DecoderSubdir);
opt.ViewerFunction = char(opt.ViewerFunction);
opt.SortBy = char(opt.SortBy);
opt.TopN = round(opt.TopN);

paths = struct();
paths.decoderDir = fullfile(sessionDir,'04_decoder',opt.DecoderSubdir);
paths.errorTrials = fullfile(paths.decoderDir,'error_trials.csv');
paths.predictions = fullfile(paths.decoderDir,'predictions.csv');
paths.summary = fullfile(paths.decoderDir,'accuracy_summary.json');
paths.decodeWindows = fullfile(sessionDir,'01_behavior','decode_windows.csv');
paths.trialEvents = fullfile(sessionDir,'01_behavior','trial_events.csv');
paths.frameMeta = fullfile(sessionDir,'03_fusi_processed','frame_metadata.csv');
paths.manifest = fullfile(sessionDir,'00_manifest','session_manifest.json');

if ~isfile(paths.errorTrials)
    error('error_trials.csv not found: %s', paths.errorTrials);
end
if ~isfile(paths.predictions)
    warning('predictions.csv not found: %s', paths.predictions);
end
if ~isfile(paths.decodeWindows)
    error('decode_windows.csv not found: %s', paths.decodeWindows);
end
if ~isfile(paths.trialEvents)
    error('trial_events.csv not found: %s', paths.trialEvents);
end
if ~isfile(paths.frameMeta)
    error('frame_metadata.csv not found: %s', paths.frameMeta);
end

outDir = fullfile(paths.decoderDir,'error_review');
if ~exist(outDir,'dir'), mkdir(outDir); end

fprintf('[HTBCI Error Review] Loading error trials:\n  %s\n', paths.errorTrials);
errTbl = readtable(paths.errorTrials);
decodeTbl = readtable(paths.decodeWindows);
trialTbl = readtable(paths.trialEvents);
frameTbl = readtable(paths.frameMeta);

sessionId = getSessionId(sessionDir, paths.manifest);

if isempty(errTbl) || height(errTbl) == 0
    warning('No error trials found. Creating empty report.');
end

% Normalize and keep one row per error trial if repeated-CV produced duplicate rows.
% Prefer the lowest confidence row for each unique trial/config, because it is
% most useful for manual review.
errTbl = normalizeErrorTable(errTbl);

% Sort
errTbl = sortErrorTable(errTbl, opt.SortBy);

% Limit TopN
nAllErrors = height(errTbl);
nReview = min(opt.TopN, nAllErrors);
errReview = errTbl(1:nReview,:);

% Build checklist
checklist = buildChecklist(errReview, decodeTbl, trialTbl, frameTbl, sessionDir, opt.ViewerFunction);

checklistFile = fullfile(outDir,'error_review_checklist.csv');
writetable(checklist, checklistFile);

% Notes template
notes = checklist(:, {'review_rank','trial_id','actual_label','predicted_label','confidence','decode_frame_1','decode_frame_2','decode_frame_3'});
notes.review_status = repmat("pending", height(notes), 1);
notes.image_quality = repmat("", height(notes), 1);
notes.task_timing_ok = repmat("", height(notes), 1);
notes.label_boundary_issue = repmat("", height(notes), 1);
notes.possible_reason = repmat("", height(notes), 1);
notes.reviewer_notes = repmat("", height(notes), 1);
notesFile = fullfile(outDir,'error_review_notes_template.csv');
writetable(notes, notesFile);

% Jump commands
cmdFile = fullfile(outDir,'replay_jump_commands.m');
writeText(cmdFile, buildReplayJumpCommands(sessionDir, checklist, opt.ViewerFunction));

% Summary
summary = buildSummary(sessionId, sessionDir, errTbl, checklist, paths);
summaryFile = fullfile(outDir,'error_review_summary.json');
writeJson(summaryFile, summary);

% Markdown report
reportFile = fullfile(outDir,'error_review_report.md');
writeText(reportFile, buildMarkdownReport(summary, checklist, outDir, opt));

fprintf('[HTBCI Error Review] Done.\n');
fprintf('Error review folder:\n  %s\n', outDir);
fprintf('Checklist:\n  %s\n', checklistFile);
fprintf('Replay commands:\n  %s\n', cmdFile);

results = struct();
results.session_id = sessionId;
results.outDir = outDir;
results.checklist = checklist;
results.summary = summary;
results.checklistFile = checklistFile;
results.notesTemplateFile = notesFile;
results.jumpCommandsFile = cmdFile;
end

% =========================================================================
% Core builders
% =========================================================================
function errTbl = normalizeErrorTable(errTbl)
% Ensure key columns exist and one row per trial_id/config/repeat where possible.
needed = {'trial_id','actual_label','predicted_label','confidence','decode_frame_1','decode_frame_2','decode_frame_3'};
for i = 1:numel(needed)
    if ~ismember(needed{i}, errTbl.Properties.VariableNames)
        errTbl.(needed{i}) = NaN(height(errTbl),1);
    end
end

% Convert string confidence to numeric if needed.
if ~isnumeric(errTbl.confidence)
    errTbl.confidence = str2double(string(errTbl.confidence));
end

% If there are many repeated rows from repeated-CV, keep the lowest-confidence
% error per trial_id + actual/predicted combination.
key = strings(height(errTbl),1);
for i = 1:height(errTbl)
    key(i) = sprintf('%g_%g_%g', getRowNum(errTbl,'trial_id',i), getRowNum(errTbl,'actual_label',i), getRowNum(errTbl,'predicted_label',i));
end
[u,~,ic] = unique(key);
keep = false(height(errTbl),1);
for k = 1:numel(u)
    rows = find(ic == k);
    conf = errTbl.confidence(rows);
    conf(~isfinite(conf)) = Inf;
    [~,minIdx] = min(conf);
    keep(rows(minIdx)) = true;
end
errTbl = errTbl(keep,:);
end

function errTbl = sortErrorTable(errTbl, sortBy)
if isempty(errTbl), return; end
switch lower(sortBy)
    case 'confidence_asc'
        if ismember('confidence', errTbl.Properties.VariableNames)
            [~,ord] = sort(errTbl.confidence,'ascend','MissingPlacement','last');
            errTbl = errTbl(ord,:);
        end
    case 'trial_id'
        if ismember('trial_id', errTbl.Properties.VariableNames)
            [~,ord] = sort(errTbl.trial_id,'ascend');
            errTbl = errTbl(ord,:);
        end
    case 'decode_frame'
        if ismember('decode_frame_1', errTbl.Properties.VariableNames)
            [~,ord] = sort(errTbl.decode_frame_1,'ascend');
            errTbl = errTbl(ord,:);
        end
end
end

function checklist = buildChecklist(errTbl, decodeTbl, trialTbl, frameTbl, sessionDir, viewerFunction)
n = height(errTbl);
checklist = table();
checklist.review_rank = (1:n)';
checklist.session_dir = repmat(string(sessionDir), n, 1);

% Pull core columns.
checklist.trial_idx = getOrNan(errTbl,'trial_idx',n);
checklist.trial_id = getOrNan(errTbl,'trial_id',n);
checklist.actual_label = getOrNan(errTbl,'actual_label',n);
checklist.predicted_label = getOrNan(errTbl,'predicted_label',n);
checklist.confidence = getOrNan(errTbl,'confidence',n);
checklist.fold = getOrNan(errTbl,'fold',n);
checklist.repeat = getOrNan(errTbl,'repeat',n);
checklist.decode_frame_1 = getOrNan(errTbl,'decode_frame_1',n);
checklist.decode_frame_2 = getOrNan(errTbl,'decode_frame_2',n);
checklist.decode_frame_3 = getOrNan(errTbl,'decode_frame_3',n);

% Add trial event metadata.
target_acquire = NaN(n,1); target_hold = NaN(n,1); reward = NaN(n,1);
trial_success = NaN(n,1); target_x = NaN(n,1); target_y = NaN(n,1);
for i = 1:n
    j = checklist.trial_idx(i);
    if isfinite(j) && j >= 1 && j <= height(trialTbl)
        target_acquire(i) = getTableValue(trialTbl,j,'target_acquire',NaN);
        target_hold(i) = getTableValue(trialTbl,j,'target_hold',NaN);
        reward(i) = getTableValue(trialTbl,j,'reward',NaN);
        trial_success(i) = getTableValue(trialTbl,j,'success',NaN);
        target_x(i) = getTableValue(trialTbl,j,'target_x',NaN);
        target_y(i) = getTableValue(trialTbl,j,'target_y',NaN);
    end
end
checklist.trial_success = trial_success;
checklist.target_acquire = target_acquire;
checklist.target_hold = target_hold;
checklist.reward = reward;
checklist.target_x = target_x;
checklist.target_y = target_y;

% Add decode table details.
window_valid = false(n,1); window_valid_success_only = false(n,1);
decode_labels = strings(n,1); decode_phases = strings(n,1); invalid_reason = strings(n,1);
for i = 1:n
    j = checklist.trial_idx(i);
    if isfinite(j) && j >= 1 && j <= height(decodeTbl)
        window_valid(i) = getTableLogical(decodeTbl,j,'window_valid',false);
        window_valid_success_only(i) = getTableLogical(decodeTbl,j,'window_valid_success_only',false);
        decode_labels(i) = getTableString(decodeTbl,j,'decode_labels','');
        decode_phases(i) = getTableString(decodeTbl,j,'decode_phases','');
        invalid_reason(i) = getTableString(decodeTbl,j,'invalid_reason','');
    end
end
checklist.window_valid = window_valid;
checklist.window_valid_success_only = window_valid_success_only;
checklist.decode_labels = decode_labels;
checklist.decode_phases = decode_phases;
checklist.invalid_reason = invalid_reason;

% Add frame timing details for I1/I2/I3.
t1 = NaN(n,1); t2 = NaN(n,1); t3 = NaN(n,1);
phase1 = strings(n,1); phase2 = strings(n,1); phase3 = strings(n,1);
for i = 1:n
    [t1(i), phase1(i)] = frameInfo(frameTbl, checklist.decode_frame_1(i));
    [t2(i), phase2(i)] = frameInfo(frameTbl, checklist.decode_frame_2(i));
    [t3(i), phase3(i)] = frameInfo(frameTbl, checklist.decode_frame_3(i));
end
checklist.timestamp_1 = t1;
checklist.timestamp_2 = t2;
checklist.timestamp_3 = t3;
checklist.phase_1 = phase1;
checklist.phase_2 = phase2;
checklist.phase_3 = phase3;

% Suggested review priority.
priority = strings(n,1);
for i = 1:n
    if isfinite(checklist.confidence(i)) && checklist.confidence(i) < 0.60
        priority(i) = "low_confidence_boundary_case";
    elseif checklist.actual_label(i) == checklist.predicted_label(i)
        priority(i) = "not_error_check_source";
    elseif ~checklist.window_valid_success_only(i)
        priority(i) = "window_or_success_issue";
    else
        priority(i) = "standard_error_review";
    end
end
checklist.review_priority = priority;

% Command snippets.
cmd = strings(n,1);
for i = 1:n
    if isfinite(checklist.decode_frame_1(i))
        cmd(i) = sprintf("%s('%s'); %% then jump to frame %d, trial %g", ...
            viewerFunction, sessionDir, round(checklist.decode_frame_1(i)), checklist.trial_id(i));
    else
        cmd(i) = sprintf("%s('%s'); %% inspect trial %g", viewerFunction, sessionDir, checklist.trial_id(i));
    end
end
checklist.replay_command = cmd;
end

function [t, phase] = frameInfo(frameTbl, frameIdx)
t = NaN; phase = "";
if ~isfinite(frameIdx), return; end
k = round(frameIdx);
if k < 1 || k > height(frameTbl), return; end
t = getTableValue(frameTbl,k,'frame_timestamp_rel',NaN);
phase = getTableString(frameTbl,k,'phase_by_behavior','');
end

function summary = buildSummary(sessionId, sessionDir, errTbl, checklist, paths)
summary = struct();
summary.session_id = sessionId;
summary.session_dir = sessionDir;
summary.created_at = datestr(now,'yyyy-mm-dd HH:MM:SS');
summary.decoder_dir = paths.decoderDir;
summary.error_trials_raw_rows = height(errTbl);
summary.error_review_rows = height(checklist);
summary.unique_error_trials = numel(unique(checklist.trial_id(isfinite(checklist.trial_id))));
summary.mean_confidence = mean(checklist.confidence(isfinite(checklist.confidence)));
summary.min_confidence = min(checklist.confidence(isfinite(checklist.confidence)));
summary.max_confidence = max(checklist.confidence(isfinite(checklist.confidence)));
summary.low_confidence_errors_lt_0p60 = sum(checklist.confidence < 0.60);
summary.actual_to_predicted_breakdown = errorPairBreakdown(checklist);
summary.outputs.error_review_checklist = 'error_review_checklist.csv';
summary.outputs.error_review_notes_template = 'error_review_notes_template.csv';
summary.outputs.replay_jump_commands = 'replay_jump_commands.m';
summary.outputs.error_review_report = 'error_review_report.md';
end

function s = errorPairBreakdown(checklist)
s = struct();
for i = 1:height(checklist)
    a = checklist.actual_label(i);
    p = checklist.predicted_label(i);
    if isfinite(a) && isfinite(p)
        field = matlab.lang.makeValidName(sprintf('actual_%g_pred_%g', a, p));
        if ~isfield(s, field), s.(field) = 0; end
        s.(field) = s.(field) + 1;
    end
end
end

% =========================================================================
% Output builders
% =========================================================================
function txt = buildReplayJumpCommands(sessionDir, checklist, viewerFunction)
lines = {};
lines{end+1} = sprintf('%% Auto-generated replay jump commands for HTBCI error review');
lines{end+1} = sprintf('%% Created: %s', datestr(now));
lines{end+1} = sprintf('sessionDir = ''%s'';', sessionDir);
lines{end+1} = sprintf('viewerFcn = ''%s'';', viewerFunction);
lines{end+1} = '';
lines{end+1} = '%% Open the standard Replay Viewer first:';
lines{end+1} = sprintf('%s(sessionDir);', viewerFunction);
lines{end+1} = '';
lines{end+1} = '%% Manual review list:';
for i = 1:height(checklist)
    lines{end+1} = sprintf('%% #%02d | trial_id=%g | actual=%g | predicted=%g | conf=%.3f | decode frames=%g/%g/%g', ...
        checklist.review_rank(i), checklist.trial_id(i), checklist.actual_label(i), checklist.predicted_label(i), ...
        checklist.confidence(i), checklist.decode_frame_1(i), checklist.decode_frame_2(i), checklist.decode_frame_3(i));
end
lines{end+1} = '';
lines{end+1} = '%% Current viewer v0.2 supports manual frame entry and "jump to decode" for current trial.';
lines{end+1} = '%% For each row above, enter decode_frame_1 in the Frame box, then step I1/I2/I3.';
txt = joinLines(lines);
end

function txt = buildMarkdownReport(summary, checklist, outDir, opt)
lines = {};
lines{end+1} = '# HTBCI Error Trial Review Report V0.1';
lines{end+1} = '';
lines{end+1} = sprintf('- session_id: `%s`', summary.session_id);
lines{end+1} = sprintf('- created_at: %s', summary.created_at);
lines{end+1} = sprintf('- decoder_dir: `%s`', summary.decoder_dir);
lines{end+1} = sprintf('- output_dir: `%s`', outDir);
lines{end+1} = '';
lines{end+1} = '## Summary';
lines{end+1} = sprintf('- error review rows: %d', summary.error_review_rows);
lines{end+1} = sprintf('- unique error trials: %d', summary.unique_error_trials);
lines{end+1} = sprintf('- mean confidence: %.3f', summary.mean_confidence);
lines{end+1} = sprintf('- confidence range: %.3f to %.3f', summary.min_confidence, summary.max_confidence);
lines{end+1} = sprintf('- low-confidence errors < 0.60: %d', summary.low_confidence_errors_lt_0p60);
lines{end+1} = '';
lines{end+1} = '## Actual → predicted error pairs';
fields = fieldnames(summary.actual_to_predicted_breakdown);
if isempty(fields)
    lines{end+1} = '- No error-pair breakdown available.';
else
    for i = 1:numel(fields)
        lines{end+1} = sprintf('- %s: %d', fields{i}, summary.actual_to_predicted_breakdown.(fields{i}));
    end
end
lines{end+1} = '';
lines{end+1} = '## Review protocol';
lines{end+1} = '1. Open `HTBCI_replay_session_viewer_v0_2` with this session folder.';
lines{end+1} = '2. Use `error_review_checklist.csv` to identify each error trial.';
lines{end+1} = '3. Enter `decode_frame_1` in the frame box, then step through I1/I2/I3.';
lines{end+1} = '4. Record notes in `error_review_notes_template.csv`.';
lines{end+1} = '';
lines{end+1} = '## Recommended checks';
lines{end+1} = '- Image quality: dark frame, bright artifact, vascular drift, motion artifact.';
lines{end+1} = '- Timing: whether I1/I2/I3 are within expected memory/decode window.';
lines{end+1} = '- Label: whether actual/predicted error is low-confidence boundary case.';
lines{end+1} = '- Class bias: whether errors concentrate in one actual → predicted direction.';
lines{end+1} = '';
lines{end+1} = '## Top review rows';
lines{end+1} = '';
lines{end+1} = '| Rank | Trial | Actual | Predicted | Confidence | Frames | Priority |';
lines{end+1} = '|---:|---:|---:|---:|---:|---|---|';
n = min(height(checklist), 20);
for i = 1:n
    lines{end+1} = sprintf('| %d | %g | %g | %g | %.3f | %g/%g/%g | %s |', ...
        checklist.review_rank(i), checklist.trial_id(i), checklist.actual_label(i), checklist.predicted_label(i), ...
        checklist.confidence(i), checklist.decode_frame_1(i), checklist.decode_frame_2(i), checklist.decode_frame_3(i), ...
        char(checklist.review_priority(i)));
end
txt = joinLines(lines);
end

% =========================================================================
% Utilities
% =========================================================================
function x = getOrNan(tbl,varName,n)
if ismember(varName, tbl.Properties.VariableNames)
    x = tbl.(varName);
    if iscell(x) || isstring(x) || ischar(x)
        x = str2double(string(x));
    end
    x = double(x(:));
else
    x = NaN(n,1);
end
end

function x = getRowNum(tbl,varName,row)
x = NaN;
if ismember(varName, tbl.Properties.VariableNames)
    col = tbl.(varName);
    val = col(row);
    if iscell(val), val = val{1}; end
    if isstring(val) || ischar(val), val = str2double(string(val)); end
    if isnumeric(val) || islogical(val), x = double(val(1)); end
end
end

function x = getTableValue(tbl,row,varName,default)
if nargin < 4, default = NaN; end
x = default;
try
    if row < 1 || row > height(tbl), return; end
    if ismember(varName, tbl.Properties.VariableNames)
        col = tbl.(varName);
        val = col(row);
        if iscell(val), val = val{1}; end
        if isstring(val) || ischar(val), val = str2double(string(val)); end
        if isnumeric(val) || islogical(val), x = double(val(1)); end
    end
catch
    x = default;
end
end

function s = getTableString(tbl,row,varName,default)
if nargin < 4, default = ''; end
s = string(default);
try
    if row < 1 || row > height(tbl), return; end
    if ismember(varName, tbl.Properties.VariableNames)
        col = tbl.(varName);
        val = col(row);
        if iscell(val), val = val{1}; end
        s = string(val);
    end
catch
    s = string(default);
end
end

function tf = getTableLogical(tbl,row,varName,default)
if nargin < 4, default = false; end
tf = default;
try
    if row < 1 || row > height(tbl), return; end
    if ismember(varName, tbl.Properties.VariableNames)
        col = tbl.(varName);
        val = col(row);
        if iscell(val), val = val{1}; end
        if islogical(val)
            tf = logical(val);
        elseif isnumeric(val)
            tf = val ~= 0;
        elseif isstring(val) || ischar(val)
            ss = lower(strtrim(char(val)));
            tf = any(strcmp(ss, {'true','1','yes'}));
        end
    end
catch
    tf = default;
end
end

function sessionId = getSessionId(sessionDir, manifestFile)
[~,sessionId] = fileparts(sessionDir);
if isfile(manifestFile)
    try
        m = jsondecode(fileread(manifestFile));
        if isfield(m,'session_id')
            sessionId = char(m.session_id);
        end
    catch
    end
end
end

function writeJson(filePath, s)
try
    txt = jsonencode(s,'PrettyPrint',true);
catch
    txt = jsonencode(s);
end
writeText(filePath, txt);
end

function writeText(fp,txt)
fid = fopen(fp,'w');
if fid < 0, error('Cannot write: %s', fp); end
c = onCleanup(@()fclose(fid));
fprintf(fid,'%s',txt);
end

function txt = joinLines(lines)
if isempty(lines), txt = ''; return; end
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
if ~isempty(txt), txt = txt(1:end-1); end
end
