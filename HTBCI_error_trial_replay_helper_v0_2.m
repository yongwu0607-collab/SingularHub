function results = HTBCI_error_trial_replay_helper_v0_2(sessionDir, varargin)
% HTBCI_error_trial_replay_helper_v0_2
% -------------------------------------------------------------------------
% Error-trial review helper for Hantong HTBCI standard session package.
%
% Purpose:
%   Read decoder error_trials.csv and generate a structured error-review
%   package for use with HTBCI_replay_session_viewer_v0_2.m.
%
% Improvements over V0.1:
%   1) No hard warning if predictions.csv is missing.
%   2) Automatically searches common prediction-file names.
%   3) Auto-detects decoder subdir if DecoderSubdir='auto'.
%   4) Adds error_pair_summary.csv and confidence_bin_summary.csv.
%   5) Adds review priority, suspected category, and a cleaner notes template.
%   6) Creates replay_review_steps.m with explicit frame-by-frame review steps.
%
% Input:
%   sessionDir/
%       04_decoder/<DecoderSubdir>/error_trials.csv
%       01_behavior/decode_windows.csv
%       01_behavior/trial_events.csv
%       03_fusi_processed/frame_metadata.csv
%
% Output:
%   04_decoder/<DecoderSubdir>/error_review_v0_2/
%       error_review_checklist.csv
%       error_pair_summary.csv
%       confidence_bin_summary.csv
%       error_review_summary.json
%       error_review_report.md
%       error_review_notes_template.csv
%       replay_review_steps.m
%       review_readme.txt
%
% Usage:
%   results = HTBCI_error_trial_replay_helper_v0_2( ...
%       'E:\singularHub\HTBCI_sessions\HTBCI_Caltech_S1_R1_20260515_135613');
%
% Optional name-value:
%   'DecoderSubdir'       'pca_lda_v0_2_2' or 'auto'
%   'ViewerFunction'      'HTBCI_replay_session_viewer_v0_2'
%   'TopN'                50
%   'SortBy'              'confidence_asc' | 'trial_id' | 'decode_frame'
%   'ConfidenceLow'       0.60
%   'ConfidenceHigh'      0.80
%
% Version: V0.2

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
addParameter(p,'ConfidenceLow',0.60,@(x)isnumeric(x)&&isscalar(x)&&x>0&&x<1);
addParameter(p,'ConfidenceHigh',0.80,@(x)isnumeric(x)&&isscalar(x)&&x>0&&x<=1);
parse(p,varargin{:});
opt = p.Results;
opt.DecoderSubdir = char(opt.DecoderSubdir);
opt.ViewerFunction = char(opt.ViewerFunction);
opt.SortBy = char(opt.SortBy);
opt.TopN = round(opt.TopN);

if strcmpi(opt.DecoderSubdir,'auto')
    opt.DecoderSubdir = autoDetectDecoderSubdir(sessionDir);
end

paths = struct();
paths.decoderDir = fullfile(sessionDir,'04_decoder',opt.DecoderSubdir);
paths.errorTrials = fullfile(paths.decoderDir,'error_trials.csv');
paths.predictionFile = findPredictionFile(paths.decoderDir);
paths.decodeWindows = fullfile(sessionDir,'01_behavior','decode_windows.csv');
paths.trialEvents = fullfile(sessionDir,'01_behavior','trial_events.csv');
paths.frameMeta = fullfile(sessionDir,'03_fusi_processed','frame_metadata.csv');
paths.manifest = fullfile(sessionDir,'00_manifest','session_manifest.json');

if ~isfolder(paths.decoderDir)
    error('Decoder directory not found: %s', paths.decoderDir);
end
if ~isfile(paths.errorTrials)
    error('error_trials.csv not found: %s', paths.errorTrials);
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

outDir = fullfile(paths.decoderDir,'error_review_v0_2');
if ~exist(outDir,'dir'), mkdir(outDir); end

fprintf('[HTBCI Error Review V0.2] Session:\n  %s\n', sessionDir);
fprintf('[HTBCI Error Review V0.2] Decoder directory:\n  %s\n', paths.decoderDir);
fprintf('[HTBCI Error Review V0.2] Loading error trials:\n  %s\n', paths.errorTrials);
if isfile(paths.predictionFile)
    fprintf('[HTBCI Error Review V0.2] Prediction file found:\n  %s\n', paths.predictionFile);
else
    fprintf('[HTBCI Error Review V0.2] Prediction file not required and not found. Continuing with error_trials.csv.\n');
end

errTbl = readtable(paths.errorTrials);
decodeTbl = readtable(paths.decodeWindows);
trialTbl = readtable(paths.trialEvents);
frameTbl = readtable(paths.frameMeta);
sessionId = getSessionId(sessionDir, paths.manifest);

errTbl = normalizeErrorTable(errTbl);
errTbl = sortErrorTable(errTbl, opt.SortBy);

nAllErrors = height(errTbl);
nReview = min(opt.TopN, nAllErrors);
errReview = errTbl(1:nReview,:);

checklist = buildChecklist(errReview, decodeTbl, trialTbl, frameTbl, sessionDir, opt);
pairSummary = buildPairSummary(checklist);
confSummary = buildConfidenceBinSummary(checklist, opt);

checklistFile = fullfile(outDir,'error_review_checklist.csv');
pairFile = fullfile(outDir,'error_pair_summary.csv');
confFile = fullfile(outDir,'confidence_bin_summary.csv');
notesFile = fullfile(outDir,'error_review_notes_template.csv');
stepsFile = fullfile(outDir,'replay_review_steps.m');
summaryFile = fullfile(outDir,'error_review_summary.json');
reportFile = fullfile(outDir,'error_review_report.md');
readmeFile = fullfile(outDir,'review_readme.txt');

writetable(checklist, checklistFile);
writetable(pairSummary, pairFile);
writetable(confSummary, confFile);
writetable(buildNotesTemplate(checklist), notesFile);
writeText(stepsFile, buildReplayReviewSteps(sessionDir, checklist, opt.ViewerFunction));
summary = buildSummary(sessionId, sessionDir, paths, errTbl, checklist, pairSummary, confSummary, opt);
writeJson(summaryFile, summary);
writeText(reportFile, buildMarkdownReport(summary, checklist, pairSummary, confSummary, outDir, opt));
writeText(readmeFile, buildPlainReadme(sessionDir, outDir, opt.ViewerFunction));

fprintf('[HTBCI Error Review V0.2] Done.\n');
fprintf('Output folder:\n  %s\n', outDir);
fprintf('Checklist:\n  %s\n', checklistFile);
fprintf('Review steps:\n  %s\n', stepsFile);

results = struct();
results.session_id = sessionId;
results.outDir = outDir;
results.decoderDir = paths.decoderDir;
results.predictionFile = paths.predictionFile;
results.checklist = checklist;
results.pairSummary = pairSummary;
results.confidenceSummary = confSummary;
results.summary = summary;
results.checklistFile = checklistFile;
results.notesTemplateFile = notesFile;
results.reviewStepsFile = stepsFile;
end

% =========================================================================
% Discovery
% =========================================================================
function subdir = autoDetectDecoderSubdir(sessionDir)
root = fullfile(sessionDir,'04_decoder');
if ~isfolder(root)
    error('04_decoder folder not found under sessionDir.');
end
candidates = {'pca_lda_v0_2_2','pca_lda_v0_2_1','pca_lda_v0_2','pca_lda_v0_1'};
for i = 1:numel(candidates)
    d = fullfile(root,candidates{i});
    if isfile(fullfile(d,'error_trials.csv'))
        subdir = candidates{i};
        return;
    end
end
dd = dir(fullfile(root,'pca_lda*'));
for i = 1:numel(dd)
    if dd(i).isdir && isfile(fullfile(root,dd(i).name,'error_trials.csv'))
        subdir = dd(i).name;
        return;
    end
end
error('No decoder subdir with error_trials.csv found under %s', root);
end

function fp = findPredictionFile(decoderDir)
names = { ...
    'predictions.csv', ...
    'predictions_all.csv', ...
    'all_predictions.csv', ...
    'default_aggregated_predictions.csv', ...
    'default_predictions.csv', ...
    'aggregated_predictions.csv' ...
    };
fp = '';
for i = 1:numel(names)
    f = fullfile(decoderDir,names{i});
    if isfile(f)
        fp = f;
        return;
    end
end
end

% =========================================================================
% Core builders
% =========================================================================
function errTbl = normalizeErrorTable(errTbl)
needed = {'trial_id','actual_label','predicted_label','confidence','decode_frame_1','decode_frame_2','decode_frame_3'};
for i = 1:numel(needed)
    if ~ismember(needed{i}, errTbl.Properties.VariableNames)
        errTbl.(needed{i}) = NaN(height(errTbl),1);
    end
end

for i = 1:numel(needed)
    if ~isnumeric(errTbl.(needed{i}))
        errTbl.(needed{i}) = str2double(string(errTbl.(needed{i})));
    end
end
if ismember('correct', errTbl.Properties.VariableNames)
    % Keep only rows marked as incorrect when available.
    corr = errTbl.correct;
    if ~islogical(corr)
        if isnumeric(corr)
            corr = corr ~= 0;
        else
            corr = strcmpi(string(corr),'true') | strcmp(string(corr),'1');
        end
    end
    errTbl = errTbl(~corr,:);
end

if height(errTbl) == 0
    return;
end

% Keep one representative row per actual error trial. If repeated-CV rows
% exist, choose the lowest-confidence error for manual review.
key = strings(height(errTbl),1);
for i = 1:height(errTbl)
    key(i) = sprintf('%g_%g_%g', getRowNum(errTbl,'trial_id',i), getRowNum(errTbl,'actual_label',i), getRowNum(errTbl,'predicted_label',i));
end
[~,~,ic] = unique(key);
keep = false(height(errTbl),1);
for k = 1:max(ic)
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

function checklist = buildChecklist(errTbl, decodeTbl, trialTbl, frameTbl, sessionDir, opt)
n = height(errTbl);
checklist = table();
checklist.review_rank = (1:n)';
checklist.session_dir = repmat(string(sessionDir), n, 1);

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

% Trial events
fields = {'trial_success','target_acquire','target_hold','reward','target_x','target_y'};
for f = 1:numel(fields)
    checklist.(fields{f}) = NaN(n,1);
end
for i = 1:n
    j = checklist.trial_idx(i);
    if isfinite(j) && j >= 1 && j <= height(trialTbl)
        checklist.trial_success(i) = getTableValue(trialTbl,j,'success',NaN);
        checklist.target_acquire(i) = getTableValue(trialTbl,j,'target_acquire',NaN);
        checklist.target_hold(i) = getTableValue(trialTbl,j,'target_hold',NaN);
        checklist.reward(i) = getTableValue(trialTbl,j,'reward',NaN);
        checklist.target_x(i) = getTableValue(trialTbl,j,'target_x',NaN);
        checklist.target_y(i) = getTableValue(trialTbl,j,'target_y',NaN);
    end
end

% Decode diagnostics
checklist.window_valid = false(n,1);
checklist.window_valid_success_only = false(n,1);
checklist.decode_labels = strings(n,1);
checklist.decode_phases = strings(n,1);
checklist.invalid_reason = strings(n,1);
for i = 1:n
    j = checklist.trial_idx(i);
    if isfinite(j) && j >= 1 && j <= height(decodeTbl)
        checklist.window_valid(i) = getTableLogical(decodeTbl,j,'window_valid',false);
        checklist.window_valid_success_only(i) = getTableLogical(decodeTbl,j,'window_valid_success_only',false);
        checklist.decode_labels(i) = getTableString(decodeTbl,j,'decode_labels','');
        checklist.decode_phases(i) = getTableString(decodeTbl,j,'decode_phases','');
        checklist.invalid_reason(i) = getTableString(decodeTbl,j,'invalid_reason','');
    end
end

% Frame details
[t1,ph1] = getFrameBatch(frameTbl, checklist.decode_frame_1);
[t2,ph2] = getFrameBatch(frameTbl, checklist.decode_frame_2);
[t3,ph3] = getFrameBatch(frameTbl, checklist.decode_frame_3);
checklist.timestamp_1 = t1;
checklist.timestamp_2 = t2;
checklist.timestamp_3 = t3;
checklist.phase_1 = ph1;
checklist.phase_2 = ph2;
checklist.phase_3 = ph3;

% Deltas from target acquire
checklist.dt1_to_target_acquire = checklist.target_acquire - checklist.timestamp_1;
checklist.dt2_to_target_acquire = checklist.target_acquire - checklist.timestamp_2;
checklist.dt3_to_target_acquire = checklist.target_acquire - checklist.timestamp_3;

% Review categories
checklist.confidence_bin = confidenceBin(checklist.confidence, opt);
checklist.error_pair = strings(n,1);
checklist.suspected_category = strings(n,1);
checklist.review_priority = strings(n,1);
for i = 1:n
    checklist.error_pair(i) = sprintf('actual_%g_to_pred_%g', checklist.actual_label(i), checklist.predicted_label(i));
    [checklist.suspected_category(i), checklist.review_priority(i)] = inferReviewPriority(checklist, i, opt);
end

% Suggested action and command
checklist.suggested_action = strings(n,1);
checklist.replay_command = strings(n,1);
for i = 1:n
    checklist.suggested_action(i) = "Open viewer, enter decode_frame_1, step through I1/I2/I3, record image/timing notes.";
    checklist.replay_command(i) = sprintf("%s('%s'); %% review_rank=%d, trial_id=%g, start_frame=%g", ...
        opt.ViewerFunction, sessionDir, checklist.review_rank(i), checklist.trial_id(i), checklist.decode_frame_1(i));
end
end

function [t, phase] = getFrameBatch(frameTbl, frames)
n = numel(frames);
t = NaN(n,1);
phase = strings(n,1);
for i = 1:n
    k = frames(i);
    if isfinite(k)
        kk = round(k);
        if kk >= 1 && kk <= height(frameTbl)
            t(i) = getTableValue(frameTbl,kk,'frame_timestamp_rel',NaN);
            phase(i) = getTableString(frameTbl,kk,'phase_by_behavior','');
        end
    end
end
end

function bin = confidenceBin(conf, opt)
bin = strings(numel(conf),1);
for i = 1:numel(conf)
    if ~isfinite(conf(i))
        bin(i) = "unknown";
    elseif conf(i) < opt.ConfidenceLow
        bin(i) = "low";
    elseif conf(i) < opt.ConfidenceHigh
        bin(i) = "medium";
    else
        bin(i) = "high";
    end
end
end

function [cat, priority] = inferReviewPriority(checklist, i, opt)
if ~checklist.window_valid_success_only(i)
    cat = "window_or_success_issue";
    priority = "P0_check_window";
elseif isfinite(checklist.confidence(i)) && checklist.confidence(i) < opt.ConfidenceLow
    cat = "low_confidence_boundary_case";
    priority = "P1_low_confidence";
elseif any([checklist.phase_1(i), checklist.phase_2(i), checklist.phase_3(i)] ~= "Memory")
    cat = "phase_boundary_or_timing_case";
    priority = "P1_timing";
elseif isfinite(checklist.dt3_to_target_acquire(i)) && checklist.dt3_to_target_acquire(i) < -0.05
    cat = "decode_frame_after_target_acquire";
    priority = "P0_timing";
else
    cat = "standard_error";
    priority = "P2_standard";
end
end

function pairSummary = buildPairSummary(checklist)
if height(checklist) == 0
    pairSummary = table();
    return;
end
pairs = checklist.error_pair;
u = unique(pairs);
pairSummary = table();
pairSummary.error_pair = u;
pairSummary.count = zeros(numel(u),1);
pairSummary.mean_confidence = NaN(numel(u),1);
pairSummary.min_confidence = NaN(numel(u),1);
pairSummary.max_confidence = NaN(numel(u),1);
for i = 1:numel(u)
    mask = pairs == u(i);
    pairSummary.count(i) = sum(mask);
    conf = checklist.confidence(mask);
    conf = conf(isfinite(conf));
    if ~isempty(conf)
        pairSummary.mean_confidence(i) = mean(conf);
        pairSummary.min_confidence(i) = min(conf);
        pairSummary.max_confidence(i) = max(conf);
    end
end
end

function confSummary = buildConfidenceBinSummary(checklist, opt)
bins = ["low";"medium";"high";"unknown"];
confSummary = table();
confSummary.confidence_bin = bins;
confSummary.count = zeros(numel(bins),1);
confSummary.definition = strings(numel(bins),1);
confSummary.definition(1) = sprintf("< %.2f", opt.ConfidenceLow);
confSummary.definition(2) = sprintf("%.2f to %.2f", opt.ConfidenceLow, opt.ConfidenceHigh);
confSummary.definition(3) = sprintf(">= %.2f", opt.ConfidenceHigh);
confSummary.definition(4) = "NaN or missing";
for i = 1:numel(bins)
    confSummary.count(i) = sum(checklist.confidence_bin == bins(i));
end
end

function notes = buildNotesTemplate(checklist)
baseCols = {'review_rank','trial_id','actual_label','predicted_label','confidence','confidence_bin','decode_frame_1','decode_frame_2','decode_frame_3','review_priority','suspected_category'};
notes = checklist(:, baseCols);
notes.review_status = repmat("pending", height(notes), 1);
notes.image_quality = repmat("", height(notes), 1);
notes.task_timing_ok = repmat("", height(notes), 1);
notes.label_boundary_issue = repmat("", height(notes), 1);
notes.possible_reason = repmat("", height(notes), 1);
notes.reviewer_notes = repmat("", height(notes), 1);
end

% =========================================================================
% Output builders
% =========================================================================
function txt = buildReplayReviewSteps(sessionDir, checklist, viewerFunction)
lines = {};
lines{end+1} = '% HTBCI error trial replay steps';
lines{end+1} = sprintf('%% Created: %s', datestr(now));
lines{end+1} = sprintf('sessionDir = ''%s'';', sessionDir);
lines{end+1} = '';
lines{end+1} = '% Step 1: open viewer';
lines{end+1} = sprintf('%s(sessionDir);', viewerFunction);
lines{end+1} = '';
lines{end+1} = '% Step 2: manually enter decode_frame_1 in the Frame box.';
lines{end+1} = '% Then press Next Frame twice to inspect I1/I2/I3.';
lines{end+1} = '';
for i = 1:height(checklist)
    lines{end+1} = sprintf('%% Review #%02d | trial_id=%g | actual=%g -> predicted=%g | confidence=%.3f | priority=%s', ...
        checklist.review_rank(i), checklist.trial_id(i), checklist.actual_label(i), checklist.predicted_label(i), checklist.confidence(i), char(checklist.review_priority(i)));
    lines{end+1} = sprintf('%%   Enter frame: %g, then check frames %g and %g', checklist.decode_frame_1(i), checklist.decode_frame_2(i), checklist.decode_frame_3(i));
end
txt = joinLines(lines);
end

function summary = buildSummary(sessionId, sessionDir, paths, errTbl, checklist, pairSummary, confSummary, opt)
summary = struct();
summary.session_id = sessionId;
summary.session_dir = sessionDir;
summary.created_at = datestr(now,'yyyy-mm-dd HH:MM:SS');
summary.decoder_dir = paths.decoderDir;
summary.prediction_file_found = isfile(paths.predictionFile);
summary.prediction_file = paths.predictionFile;
summary.error_trials_input_rows_after_dedup = height(errTbl);
summary.error_review_rows = height(checklist);
summary.unique_error_trials = numel(unique(checklist.trial_id(isfinite(checklist.trial_id))));
summary.mean_confidence = meanFinite(checklist.confidence);
summary.min_confidence = minFinite(checklist.confidence);
summary.max_confidence = maxFinite(checklist.confidence);
summary.low_confidence_threshold = opt.ConfidenceLow;
summary.high_confidence_threshold = opt.ConfidenceHigh;
summary.low_confidence_errors = sum(checklist.confidence_bin == "low");
summary.medium_confidence_errors = sum(checklist.confidence_bin == "medium");
summary.high_confidence_errors = sum(checklist.confidence_bin == "high");
summary.pair_summary_rows = height(pairSummary);
summary.confidence_summary_rows = height(confSummary);
summary.outputs.error_review_checklist = 'error_review_checklist.csv';
summary.outputs.error_pair_summary = 'error_pair_summary.csv';
summary.outputs.confidence_bin_summary = 'confidence_bin_summary.csv';
summary.outputs.error_review_notes_template = 'error_review_notes_template.csv';
summary.outputs.replay_review_steps = 'replay_review_steps.m';
summary.outputs.error_review_report = 'error_review_report.md';
end

function txt = buildMarkdownReport(summary, checklist, pairSummary, confSummary, outDir, opt)
lines = {};
lines{end+1} = '# HTBCI Error Trial Review Report V0.2';
lines{end+1} = '';
lines{end+1} = sprintf('- session_id: `%s`', summary.session_id);
lines{end+1} = sprintf('- created_at: %s', summary.created_at);
lines{end+1} = sprintf('- decoder_dir: `%s`', summary.decoder_dir);
lines{end+1} = sprintf('- output_dir: `%s`', outDir);
lines{end+1} = sprintf('- prediction_file_found: %s', yesNo(summary.prediction_file_found));
lines{end+1} = '';
lines{end+1} = '## Summary';
lines{end+1} = sprintf('- error review rows: %d', summary.error_review_rows);
lines{end+1} = sprintf('- unique error trials: %d', summary.unique_error_trials);
lines{end+1} = sprintf('- mean confidence: %.3f', summary.mean_confidence);
lines{end+1} = sprintf('- confidence range: %.3f to %.3f', summary.min_confidence, summary.max_confidence);
lines{end+1} = sprintf('- low / medium / high confidence errors: %d / %d / %d', summary.low_confidence_errors, summary.medium_confidence_errors, summary.high_confidence_errors);
lines{end+1} = '';
lines{end+1} = '## Error pair summary';
if height(pairSummary) == 0
    lines{end+1} = '- No error pairs available.';
else
    lines{end+1} = '| Error pair | Count | Mean confidence |';
    lines{end+1} = '|---|---:|---:|';
    for i = 1:height(pairSummary)
        lines{end+1} = sprintf('| %s | %d | %.3f |', char(pairSummary.error_pair(i)), pairSummary.count(i), pairSummary.mean_confidence(i));
    end
end
lines{end+1} = '';
lines{end+1} = '## Confidence bin summary';
lines{end+1} = '| Bin | Count | Definition |';
lines{end+1} = '|---|---:|---|';
for i = 1:height(confSummary)
    lines{end+1} = sprintf('| %s | %d | %s |', char(confSummary.confidence_bin(i)), confSummary.count(i), char(confSummary.definition(i)));
end
lines{end+1} = '';
lines{end+1} = '## Review protocol';
lines{end+1} = '1. Open HTBCI_replay_session_viewer_v0_2 with this session folder.';
lines{end+1} = '2. Use error_review_checklist.csv to select each error trial.';
lines{end+1} = '3. Enter decode_frame_1 in the viewer Frame box.';
lines{end+1} = '4. Step through I1/I2/I3 and record notes in error_review_notes_template.csv.';
lines{end+1} = '5. Classify likely cause: image artifact, weak signal, boundary/timing, label issue, or unknown.';
lines{end+1} = '';
lines{end+1} = '## Top review rows';
lines{end+1} = '| Rank | Trial | Actual | Predicted | Confidence | Frames | Priority |';
lines{end+1} = '|---:|---:|---:|---:|---:|---|---|';
n = min(height(checklist), 30);
for i = 1:n
    lines{end+1} = sprintf('| %d | %g | %g | %g | %.3f | %g/%g/%g | %s |', ...
        checklist.review_rank(i), checklist.trial_id(i), checklist.actual_label(i), checklist.predicted_label(i), checklist.confidence(i), ...
        checklist.decode_frame_1(i), checklist.decode_frame_2(i), checklist.decode_frame_3(i), char(checklist.review_priority(i)));
end
txt = joinLines(lines);
end

function txt = buildPlainReadme(sessionDir, outDir, viewerFunction)
txt = sprintf(['HTBCI Error Review V0.2\n\n' ...
'Session:\n%s\n\n' ...
'Output folder:\n%s\n\n' ...
'How to review:\n' ...
'1. Open MATLAB.\n' ...
'2. Run: %s(''%s'')\n' ...
'3. Open error_review_checklist.csv.\n' ...
'4. For each row, enter decode_frame_1 in the viewer Frame box.\n' ...
'5. Step through I1/I2/I3.\n' ...
'6. Record notes in error_review_notes_template.csv.\n'], sessionDir, outDir, viewerFunction, sessionDir);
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

function y = meanFinite(x)
x = x(isfinite(x));
if isempty(x), y = NaN; else, y = mean(x); end
end

function y = minFinite(x)
x = x(isfinite(x));
if isempty(x), y = NaN; else, y = min(x); end
end

function y = maxFinite(x)
x = x(isfinite(x));
if isempty(x), y = NaN; else, y = max(x); end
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

function s = yesNo(x)
if islogical(x), tf = x;
elseif isnumeric(x), tf = isfinite(x) && x ~= 0;
else, tf = false;
end
if tf, s = 'yes'; else, s = 'no'; end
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
