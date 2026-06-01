function results = HTBCI_decoder_pca_lda_v0_2_2_1(sessionDir, varargin)
% HTBCI_decoder_pca_lda_v0_2_2
% -------------------------------------------------------------------------
% Offline PCA/LDA decoder V0.2 for Hantong standard HTBCI Session Package.
%
% Goal:
%   Turn V0.1 "single 5-fold accuracy" into a stable, explainable, reviewable
%   engineering baseline.
%
% New in V0.2:
%   1) Repeated stratified CV: default 5-fold x 20 repeats
%   2) Baseline comparison:
%        - raw mean image + LDA
%        - log mean image + LDA
%        - raw mean image + PCA/LDA
%        - log mean image + PCA/LDA
%        - downsample 2 + PCA/LDA
%        - downsample 4 + PCA/LDA
%   3) Optional class balancing in each repeat/fold
%   4) error_trials.csv for Replay Viewer inspection
%   5) pca_variance.png from final/default model
%   6) decoder_v0_2_report.md
%
% Required files:
%   sessionDir/01_behavior/decode_windows.csv
%   sessionDir/01_behavior/trial_events.csv
%   sessionDir/03_fusi_processed/frame_metadata.csv
%   sessionDir/03_fusi_processed/fusi_frames.mat
%
% Usage:
%   results = HTBCI_decoder_pca_lda_v0_2_2( ...
%       'E:\singularHub\HTBCI_sessions\HTBCI_Caltech_S1_R1_20260515_135613');
%
% Optional name-value:
%   'NumFolds'            5
%   'NumRepeats'          20
%   'VarianceExplained'   0.95
%   'MaxPCs'              20
%   'Regularization'      1e-3
%   'RandomSeed'          1
%   'BalanceClasses'      false
%   'RunAllBaselines'     true
%   'DefaultConfigName'   'log_pca_lda_ds1'
%
% Outputs:
%   04_decoder/pca_lda_v0_2_2/
%       baseline_comparison.csv
%       repeated_cv_predictions.csv
%       error_trials.csv
%       repeated_cv_summary.csv
%       accuracy_summary.json
%       confusion_matrix_mean.csv
%       confusion_matrix_mean.png
%       pca_variance.png
%       decoder_v0_2_report.md
%       decoder_config.json
%       decoder_log.txt
%       final_default_model.mat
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
addParameter(p,'NumFolds',5,@(x)isnumeric(x)&&isscalar(x)&&x>=2);
addParameter(p,'NumRepeats',20,@(x)isnumeric(x)&&isscalar(x)&&x>=1);
addParameter(p,'VarianceExplained',0.95,@(x)isnumeric(x)&&isscalar(x)&&x>0&&x<=1);
addParameter(p,'MaxPCs',20,@(x)isnumeric(x)&&isscalar(x)&&x>=1);
addParameter(p,'Regularization',1e-3,@(x)isnumeric(x)&&isscalar(x)&&x>=0);
addParameter(p,'RandomSeed',1,@(x)isnumeric(x)&&isscalar(x));
addParameter(p,'BalanceClasses',false,@(x)islogical(x)||isnumeric(x));
addParameter(p,'RunAllBaselines',true,@(x)islogical(x)||isnumeric(x));
addParameter(p,'DefaultConfigName','log_pca_lda_ds1',@(x)ischar(x)||isstring(x));
parse(p,varargin{:});

opt = p.Results;
opt.NumFolds = round(opt.NumFolds);
opt.NumRepeats = round(opt.NumRepeats);
opt.MaxPCs = round(opt.MaxPCs);
opt.RandomSeed = round(opt.RandomSeed);
opt.BalanceClasses = logical(opt.BalanceClasses);
opt.RunAllBaselines = logical(opt.RunAllBaselines);
opt.DefaultConfigName = char(opt.DefaultConfigName);

paths = struct();
paths.decodeWindows = fullfile(sessionDir,'01_behavior','decode_windows.csv');
paths.trialEvents   = fullfile(sessionDir,'01_behavior','trial_events.csv');
paths.frameMeta     = fullfile(sessionDir,'03_fusi_processed','frame_metadata.csv');
paths.frames        = fullfile(sessionDir,'03_fusi_processed','fusi_frames.mat');
paths.manifest      = fullfile(sessionDir,'00_manifest','session_manifest.json');

required = {'decodeWindows','trialEvents','frameMeta','frames'};
for i = 1:numel(required)
    if ~isfile(paths.(required{i}))
        error('Required file missing: %s', paths.(required{i}));
    end
end

outDir = fullfile(sessionDir,'04_decoder','pca_lda_v0_2_2');
if ~exist(outDir,'dir'), mkdir(outDir); end
logFile = fullfile(outDir,'decoder_log.txt');
writeText(logFile, sprintf('[HTBCI Decoder V0.2] Started: %s\nSessionDir: %s\n', datestr(now), sessionDir));

fprintf('[HTBCI Decoder V0.2] Loading standard session package:\n  %s\n', sessionDir);
decodeTbl = readtable(paths.decodeWindows);
trialTbl = readtable(paths.trialEvents);
frameTbl = readtable(paths.frameMeta);
sessionId = getSessionId(sessionDir, paths.manifest);

% ---------------------- Select usable trials -----------------------------
[usableRows, trialMeta] = selectUsableTrials(decodeTbl);
if isempty(usableRows)
    error('No usable trials found. Check window_valid_success_only and actual_label_consistency in decode_windows.csv.');
end

classes = unique(trialMeta.y(:))';
if numel(classes) < 2
    error('Need at least two classes for LDA. Found %d.', numel(classes));
end

fprintf('[HTBCI Decoder V0.2] Usable trials: %d | classes: %s\n', numel(trialMeta.y), mat2str(classes));
appendText(logFile, sprintf('[HTBCI Decoder V0.2] Usable trials: %d | classes: %s\n', numel(trialMeta.y), mat2str(classes)));

% Class distribution
classCounts = zeros(numel(classes),1);
for i = 1:numel(classes)
    classCounts(i) = sum(trialMeta.y == classes(i));
end

% -------------------------- Baseline configs -----------------------------
if opt.RunAllBaselines
    configs = makeBaselineConfigs();
else
    configs = makeDefaultOnlyConfig(opt.DefaultConfigName);
end

% ----------------------- Feature extraction cache ------------------------
fprintf('[HTBCI Decoder V0.2] Extracting feature sets...\n');
featureCache = struct();
for c = 1:numel(configs)
    cfg = configs(c);
    key = cfg.name;
    if ~isfield(featureCache, key)
        [X, imageShape, frameVarName] = extractDecodeWindowFeatures(paths.frames, trialMeta.decodeFrames, cfg);
        featureCache.(key).X = X;
        featureCache.(key).imageShape = imageShape;
        featureCache.(key).frameVarName = frameVarName;
        fprintf('  - %s: %d trials x %d features\n', key, size(X,1), size(X,2));
    end
end

% ----------------------- Run repeated CV per config ----------------------
allPredRows = {};
baselineRows = {};
summaryStruct = struct();

for c = 1:numel(configs)
    cfg = configs(c);
    X = featureCache.(cfg.name).X;
    y = trialMeta.y;

    fprintf('[HTBCI Decoder V0.2] Running config %d/%d: %s\n', c, numel(configs), cfg.name);
    appendText(logFile, sprintf('[Config] %s\n', cfg.name));

    cv = runRepeatedCv(X, y, trialMeta, classes, opt, cfg);

    % Store prediction table rows
    predTbl = cv.predictionTable;
    predTbl.config = repmat(string(cfg.name), height(predTbl), 1);
    allPredRows{end+1} = predTbl; %#ok<AGROW>

    % Baseline summary row
    baselineRows{end+1} = struct( ...
        'config', string(cfg.name), ...
        'feature_mode', string(cfg.featureMode), ...
        'use_log_transform', cfg.useLogTransform, ...
        'use_pca', cfg.usePca, ...
        'downsample_factor', cfg.downsampleFactor, ...
        'num_repeats', opt.NumRepeats, ...
        'num_folds', opt.NumFolds, ...
        'n_usable_trials', numel(y), ...
        'accuracy_mean', cv.accuracyMean, ...
        'accuracy_std', cv.accuracyStd, ...
        'accuracy_min', cv.accuracyMin, ...
        'accuracy_max', cv.accuracyMax, ...
        'accuracy_ci95_low', cv.accuracyCi95(1), ...
        'accuracy_ci95_high', cv.accuracyCi95(2), ...
        'mean_confidence', cv.meanConfidence, ...
        'median_num_pcs', cv.medianNumPCs ...
        ); %#ok<AGROW>

    summaryStruct.(cfg.name) = cv.summary;
end

predictionsAll = vertcat(allPredRows{:});
baselineComparison = struct2table([baselineRows{:}]);

% ----------------------- Default config detailed outputs ------------------
defaultIdx = find(strcmp({configs.name}, opt.DefaultConfigName), 1);
if isempty(defaultIdx)
    defaultIdx = 1;
    opt.DefaultConfigName = configs(defaultIdx).name;
end
defaultCfg = configs(defaultIdx);
defaultPreds = predictionsAll(strcmp(string(predictionsAll.config), string(defaultCfg.name)), :);

% Aggregate one prediction per trial for default config using majority vote
aggDefault = aggregatePredictions(defaultPreds, classes);
Cmean = confusionMatrix(aggDefault.actual_label, aggDefault.predicted_label, classes);
defaultAcc = mean(aggDefault.correct);

% Train final model on all usable trials using default config
Xdefault = featureCache.(defaultCfg.name).X;
finalModel = trainDecoderModel(Xdefault, trialMeta.y, opt, defaultCfg);
finalModel.session_id = sessionId;
finalModel.created_at = datestr(now,'yyyy-mm-dd HH:MM:SS');
finalModel.decoder_version = 'PCA_LDA_v0.2';
finalModel.config = defaultCfg;
finalModel.classLabels = classes;
finalModel.trialMeta = trialMeta;
finalModel.imageShape = featureCache.(defaultCfg.name).imageShape;
finalModel.frameVarName = featureCache.(defaultCfg.name).frameVarName;

% Error trials
errorTrials = aggDefault(~aggDefault.correct, :);

% ------------------------------ Save outputs -----------------------------
writetable(baselineComparison, fullfile(outDir,'baseline_comparison.csv'));
writetable(predictionsAll, fullfile(outDir,'repeated_cv_predictions.csv'));
writetable(aggDefault, fullfile(outDir,'predictions_default_aggregated.csv'));
writetable(errorTrials, fullfile(outDir,'error_trials.csv'));

confTbl = array2table(Cmean);
for i = 1:numel(classes)
    confTbl.Properties.VariableNames{i} = sprintf('pred_%g', classes(i));
end
confTbl.actual_label = classes(:);
confTbl = movevars(confTbl,'actual_label','Before',1);
writetable(confTbl, fullfile(outDir,'confusion_matrix_mean.csv'));
saveConfusionMatrixFigure(Cmean, classes, defaultAcc, fullfile(outDir,'confusion_matrix_mean.png'), defaultCfg.name);

% PCA variance plot for final/default model if PCA is used
if isfield(finalModel,'explained') && ~isempty(finalModel.explained)
    savePcaVarianceFigure(finalModel.explained, finalModel.numPCs, fullfile(outDir,'pca_variance.png'), defaultCfg.name);
end

save(fullfile(outDir,'final_default_model.mat'), 'finalModel', '-v7.3');

accuracySummary = buildAccuracySummary(sessionId, opt, configs, baselineComparison, ...
    classes, classCounts, defaultCfg, defaultAcc, Cmean, height(errorTrials), numel(trialMeta.y));
writeJson(fullfile(outDir,'accuracy_summary.json'), accuracySummary);

decoderConfig = struct();
decoderConfig.decoder_name = 'HTBCI PCA/LDA offline decoder';
decoderConfig.decoder_version = 'v0.2';
decoderConfig.created_at = datestr(now,'yyyy-mm-dd HH:MM:SS');
decoderConfig.session_dir = sessionDir;
decoderConfig.input_files = paths;
decoderConfig.selection_rule = 'window_valid_success_only == true AND actual_label_consistency == true';
decoderConfig.options = opt;
decoderConfig.configs = configs;
writeJson(fullfile(outDir,'decoder_config.json'), decoderConfig);

reportText = buildMarkdownReport(sessionId, opt, classes, classCounts, baselineComparison, defaultCfg, defaultAcc, ...
    height(errorTrials), outDir);
writeText(fullfile(outDir,'decoder_v0_2_report.md'), reportText);

appendText(logFile, sprintf('[HTBCI Decoder V0.2] Default config: %s\n', defaultCfg.name));
appendText(logFile, sprintf('[HTBCI Decoder V0.2] Default aggregated accuracy: %.4f\n', defaultAcc));
appendText(logFile, sprintf('[HTBCI Decoder V0.2] Outputs written to: %s\n', outDir));
appendText(logFile, sprintf('[HTBCI Decoder V0.2] Completed: %s\n', datestr(now)));

fprintf('\n[HTBCI Decoder V0.2] Done.\n');
fprintf('Default config: %s\n', defaultCfg.name);
fprintf('Default repeated-CV aggregated accuracy: %.2f%%\n', 100*defaultAcc);
fprintf('Best config by mean accuracy: %s\n', char(baselineComparison.config(argmax(baselineComparison.accuracy_mean))));
fprintf('Output folder:\n  %s\n', outDir);

results = struct();
results.session_id = sessionId;
results.outDir = outDir;
results.baselineComparison = baselineComparison;
results.predictionsAll = predictionsAll;
results.defaultAggregatedPredictions = aggDefault;
results.errorTrials = errorTrials;
results.defaultAccuracy = defaultAcc;
results.classes = classes;
results.confusion_matrix_default = Cmean;
results.summary = accuracySummary;
end

% =========================================================================
% Trial selection
% =========================================================================
function [usableRows, meta] = selectUsableTrials(decodeTbl)
usableMask = getLogicalColumn(decodeTbl,'window_valid_success_only',false(height(decodeTbl),1));
if ismember('actual_label_consistency', decodeTbl.Properties.VariableNames)
    usableMask = usableMask & getLogicalColumn(decodeTbl,'actual_label_consistency',false(height(decodeTbl),1));
end

usableRows = find(usableMask);
n = numel(usableRows);
y = NaN(n,1);
trial_id = NaN(n,1);
trial_idx = NaN(n,1);
decodeFrames = NaN(n,3);

for i = 1:n
    r = usableRows(i);
    trial_idx(i) = getTableValue(decodeTbl,r,'trial_idx',NaN);
    trial_id(i)  = getTableValue(decodeTbl,r,'trial_id',NaN);
    decodeFrames(i,:) = [ ...
        getTableValue(decodeTbl,r,'decode_frame_1',NaN), ...
        getTableValue(decodeTbl,r,'decode_frame_2',NaN), ...
        getTableValue(decodeTbl,r,'decode_frame_3',NaN)];

    labs = [ ...
        getTableValue(decodeTbl,r,'actual_label_1',NaN), ...
        getTableValue(decodeTbl,r,'actual_label_2',NaN), ...
        getTableValue(decodeTbl,r,'actual_label_3',NaN)];
    labs = labs(isfinite(labs));
    if ~isempty(labs)
        y(i) = mode(labs);
    end
end

valid = isfinite(y) & all(isfinite(decodeFrames),2);
usableRows = usableRows(valid);
meta = struct();
meta.decode_window_row = usableRows(:);
meta.trial_idx = trial_idx(valid);
meta.trial_id = trial_id(valid);
meta.decodeFrames = decodeFrames(valid,:);
meta.y = y(valid);
end

% =========================================================================
% Configs
% =========================================================================
function configs = makeBaselineConfigs()
% Safe baseline list.
% Do NOT run full-resolution LDA-only on 16896 features; it requires
% inverting a huge covariance matrix and may look like MATLAB is frozen.
% Full-resolution configs must use PCA. LDA-only is kept only after ds4.
configs = cfg('log_pca_lda_ds1',    'mean3frames', true,  true,  1);
configs(2) = cfg('raw_pca_lda_ds1', 'mean3frames', false, true,  1);
configs(3) = cfg('log_pca_lda_ds2', 'mean3frames', true,  true,  2);
configs(4) = cfg('log_pca_lda_ds4', 'mean3frames', true,  true,  4);
configs(5) = cfg('log_lda_ds4',     'mean3frames', true,  false, 4);
configs = configs(:)';
end

function configs = makeDefaultOnlyConfig(name)
% Safe single-config selector.
if strcmp(char(name),'raw_pca_lda_ds1')
    configs = cfg('raw_pca_lda_ds1','mean3frames',false,true,1);
elseif strcmp(char(name),'log_pca_lda_ds2')
    configs = cfg('log_pca_lda_ds2','mean3frames',true,true,2);
elseif strcmp(char(name),'log_pca_lda_ds4')
    configs = cfg('log_pca_lda_ds4','mean3frames',true,true,4);
elseif strcmp(char(name),'log_lda_ds4')
    configs = cfg('log_lda_ds4','mean3frames',true,false,4);
else
    configs = cfg('log_pca_lda_ds1','mean3frames',true,true,1);
end
end

function s = cfg(name, featureMode, useLog, usePca, ds)
s = struct();
s.name = name;
s.featureMode = featureMode;
s.useLogTransform = logical(useLog);
s.usePca = logical(usePca);
s.downsampleFactor = ds;
end

% =========================================================================
% Feature extraction
% =========================================================================
function [X, imageShape, frameVarName] = extractDecodeWindowFeatures(framesFile, decodeFrames, cfg)
info = whos('-file', framesFile);
names = {info.name};
if any(strcmp(names,'fusi_frames'))
    frameVarName = 'fusi_frames';
else
    frameVarName = names{1};
end

M = matfile(framesFile);
tmp = double(M.(frameVarName)(:,:,round(decodeFrames(1,1))));
if cfg.downsampleFactor > 1
    tmp = tmp(1:cfg.downsampleFactor:end, 1:cfg.downsampleFactor:end);
end
imageShape = size(tmp);
nFeat = numel(tmp);
nTrials = size(decodeFrames,1);
X = zeros(nTrials, nFeat);

for i = 1:nTrials
    fs = round(decodeFrames(i,:));
    imgs = double(M.(frameVarName)(:,:,fs));
    im = mean(imgs,3);
    if cfg.downsampleFactor > 1
        im = im(1:cfg.downsampleFactor:end, 1:cfg.downsampleFactor:end);
    end
    if cfg.useLogTransform
        im = log1p(max(im,0));
    end
    X(i,:) = im(:)';
end
end

% =========================================================================
% Repeated CV
% =========================================================================
function cv = runRepeatedCv(X, y, meta, classes, opt, cfg)
n = numel(y);
allRows = {};
repeatAcc = NaN(opt.NumRepeats,1);
repeatConfMatrices = zeros(numel(classes), numel(classes), opt.NumRepeats);
numPCsAll = [];

for rep = 1:opt.NumRepeats
    rng(opt.RandomSeed + rep - 1);

    if opt.BalanceClasses
        subset = balancedSubset(y, classes);
    else
        subset = (1:n)';
    end

    foldId = makeStratifiedFolds(y(subset), opt.NumFolds);
    pred = NaN(numel(subset),1);
    conf = NaN(numel(subset),1);
    foldUsed = NaN(numel(subset),1);
    pcsUsed = NaN(max(foldId),1);

    for f = 1:max(foldId)
        localTest = foldId == f;
        localTrain = ~localTest;
        trainIdx = subset(localTrain);
        testIdx = subset(localTest);

        model = trainDecoderModel(X(trainIdx,:), y(trainIdx), opt, cfg);
        [yp, cf] = predictDecoderModel(model, X(testIdx,:));

        pred(localTest) = yp;
        conf(localTest) = cf;
        foldUsed(localTest) = f;
        if isfield(model,'numPCs')
            pcsUsed(f) = model.numPCs;
        else
            pcsUsed(f) = size(X,2);
        end
    end

    ySub = y(subset);
    correct = pred == ySub;
    repeatAcc(rep) = mean(correct);
    repeatConfMatrices(:,:,rep) = confusionMatrix(ySub, pred, classes);
    numPCsAll = [numPCsAll; pcsUsed(:)]; %#ok<AGROW>

    tbl = table();
    tbl.repeat = rep * ones(numel(subset),1);
    tbl.trial_idx = meta.trial_idx(subset);
    tbl.trial_id = meta.trial_id(subset);
    tbl.actual_label = ySub(:);
    tbl.predicted_label = pred(:);
    tbl.correct = correct(:);
    tbl.confidence = conf(:);
    tbl.fold = foldUsed(:);
    tbl.decode_frame_1 = meta.decodeFrames(subset,1);
    tbl.decode_frame_2 = meta.decodeFrames(subset,2);
    tbl.decode_frame_3 = meta.decodeFrames(subset,3);
    allRows{end+1} = tbl; %#ok<AGROW>
end

predictionTable = vertcat(allRows{:});
cv = struct();
cv.predictionTable = predictionTable;
cv.repeatAccuracy = repeatAcc;
cv.accuracyMean = mean(repeatAcc);
cv.accuracyStd = std(repeatAcc);
cv.accuracyMin = min(repeatAcc);
cv.accuracyMax = max(repeatAcc);
cv.accuracyCi95 = mean(repeatAcc) + [-1 1] * 1.96 * std(repeatAcc) / sqrt(numel(repeatAcc));
cv.meanConfidence = mean(predictionTable.confidence(isfinite(predictionTable.confidence)));
cv.medianNumPCs = median(numPCsAll(isfinite(numPCsAll)));
cv.meanConfusionMatrix = mean(repeatConfMatrices,3);
cv.summary = struct('accuracy_mean',cv.accuracyMean,'accuracy_std',cv.accuracyStd, ...
    'accuracy_min',cv.accuracyMin,'accuracy_max',cv.accuracyMax, ...
    'accuracy_ci95_low',cv.accuracyCi95(1),'accuracy_ci95_high',cv.accuracyCi95(2), ...
    'mean_confidence',cv.meanConfidence,'median_num_pcs',cv.medianNumPCs);
end

function subset = balancedSubset(y, classes)
counts = zeros(numel(classes),1);
for i = 1:numel(classes)
    counts(i) = sum(y == classes(i));
end
nMin = min(counts);
subset = [];
for i = 1:numel(classes)
    idx = find(y == classes(i));
    idx = idx(randperm(numel(idx)));
    subset = [subset; idx(1:nMin)]; %#ok<AGROW>
end
subset = subset(randperm(numel(subset)));
end

function foldId = makeStratifiedFolds(y, requestedFolds)
classes = unique(y(:))';
counts = zeros(size(classes));
for i = 1:numel(classes)
    counts(i) = sum(y == classes(i));
end
numFolds = min([requestedFolds, counts]);
if numFolds < 2
    error('Not enough samples per class for cross-validation.');
end

foldId = zeros(size(y));
for i = 1:numel(classes)
    idx = find(y == classes(i));
    idx = idx(randperm(numel(idx)));
    for k = 1:numel(idx)
        foldId(idx(k)) = mod(k-1,numFolds) + 1;
    end
end
end

% =========================================================================
% Model training and prediction
% =========================================================================
function model = trainDecoderModel(X, y, opt, cfg)
classes = unique(y(:))';

mu = mean(X,1);
sigma = std(X,0,1);
sigma(~isfinite(sigma) | sigma == 0) = 1;
Xz = bsxfun(@rdivide, bsxfun(@minus, X, mu), sigma);

model = struct();
model.mu = mu;
model.sigma = sigma;
model.classes = classes;
model.cfg = cfg;

if ~cfg.usePca && size(Xz,2) > 3000
    error('Unsafe LDA-only config: %d features without PCA. Use PCA or downsample to <=3000 features.', size(Xz,2));
end

if cfg.usePca
    pcMean = mean(Xz,1);
    Xc = bsxfun(@minus, Xz, pcMean);
    [~,S,V] = svd(Xc,'econ');
    latent = diag(S).^2 / max(1,size(X,1)-1);
    if isempty(latent) || sum(latent)==0
        explained = ones(size(latent));
    else
        explained = latent / sum(latent);
    end
    cumExp = cumsum(explained);
    idx = find(cumExp >= opt.VarianceExplained,1,'first');
    if isempty(idx), idx = numel(latent); end
    numPCs = min([idx, opt.MaxPCs, size(V,2)]);
    numPCs = max(1,numPCs);
    coeff = V(:,1:numPCs);
    Z = Xc * coeff;

    model.pcMean = pcMean;
    model.coeff = coeff;
    model.explained = explained;
    model.numPCs = numPCs;
else
    Z = Xz;
    model.pcMean = [];
    model.coeff = [];
    model.explained = [];
    model.numPCs = size(Z,2);
end

[means, priors, invSigma] = fitRegularizedLda(Z, y, classes, opt.Regularization);
model.ldaMeans = means;
model.ldaPriors = priors;
model.ldaInvSigma = invSigma;
model.regularization = opt.Regularization;
end

function [means, priors, invSigma] = fitRegularizedLda(X, y, classes, reg)
n = size(X,1);
p = size(X,2);
c = numel(classes);
means = zeros(c,p);
priors = zeros(c,1);
Sigma = zeros(p,p);

for i = 1:c
    mask = y == classes(i);
    Xi = X(mask,:);
    priors(i) = sum(mask) / n;
    means(i,:) = mean(Xi,1);
    Xc = bsxfun(@minus, Xi, means(i,:));
    Sigma = Sigma + Xc' * Xc;
end

den = max(1,n-c);
Sigma = Sigma / den;
scale = trace(Sigma) / max(1,p);
if ~isfinite(scale) || scale <= 0, scale = 1; end
Sigma = Sigma + reg * scale * eye(p);
invSigma = pinv(Sigma);
end

function [yp, conf] = predictDecoderModel(model, X)
Xz = bsxfun(@rdivide, bsxfun(@minus, X, model.mu), model.sigma);
if model.cfg.usePca
    Xc = bsxfun(@minus, Xz, model.pcMean);
    Z = Xc * model.coeff;
else
    Z = Xz;
end

classes = model.classes;
means = model.ldaMeans;
priors = model.ldaPriors;
invS = model.ldaInvSigma;

n = size(Z,1);
c = numel(classes);
scores = zeros(n,c);
for i = 1:c
    m = means(i,:);
    scores(:,i) = Z * invS * m' - 0.5 * (m * invS * m') + log(max(priors(i),eps));
end

[~,idx] = max(scores,[],2);
yp = classes(idx)';

scores = bsxfun(@minus, scores, max(scores,[],2));
P = exp(scores);
P = bsxfun(@rdivide, P, sum(P,2));
conf = max(P,[],2);
end

% =========================================================================
% Aggregation, matrices, figures
% =========================================================================
function agg = aggregatePredictions(predTbl, classes)
[G, trial_id] = findgroups(predTbl.trial_id);
n = max(G);
actual = splitapply(@(x)x(1), predTbl.actual_label, G);
trial_idx = splitapply(@(x)x(1), predTbl.trial_idx, G);
df1 = splitapply(@(x)x(1), predTbl.decode_frame_1, G);
df2 = splitapply(@(x)x(1), predTbl.decode_frame_2, G);
df3 = splitapply(@(x)x(1), predTbl.decode_frame_3, G);

pred = NaN(n,1);
conf = NaN(n,1);
for i = 1:n
    mask = G == i;
    p = predTbl.predicted_label(mask);
    pred(i) = mode(p);
    conf(i) = mean(predTbl.confidence(mask),'omitnan');
end
correct = pred == actual;

agg = table();
agg.trial_idx = trial_idx;
agg.trial_id = trial_id;
agg.actual_label = actual;
agg.predicted_label = pred;
agg.correct = correct;
agg.mean_confidence = conf;
agg.decode_frame_1 = df1;
agg.decode_frame_2 = df2;
agg.decode_frame_3 = df3;
end

function C = confusionMatrix(yTrue, yPred, classes)
C = zeros(numel(classes), numel(classes));
for i = 1:numel(yTrue)
    r = find(classes == yTrue(i),1);
    c = find(classes == yPred(i),1);
    if ~isempty(r) && ~isempty(c)
        C(r,c) = C(r,c) + 1;
    end
end
end

function saveConfusionMatrixFigure(C, classes, accuracy, filePath, configName)
fig = figure('Visible','off','Color','w','Position',[100 100 650 540]);
imagesc(C);
axis image;
colorbar;
title(sprintf('V0.2 Default Aggregated Confusion Matrix | %s | Acc %.1f%%', configName, 100*accuracy), 'FontWeight','bold', 'Interpreter','none');
xlabel('Predicted label');
ylabel('Actual label');
set(gca,'XTick',1:numel(classes),'XTickLabel',cellstr(num2str(classes(:))));
set(gca,'YTick',1:numel(classes),'YTickLabel',cellstr(num2str(classes(:))));
for r = 1:size(C,1)
    for c = 1:size(C,2)
        text(c,r,num2str(C(r,c)), 'HorizontalAlignment','center', 'FontWeight','bold');
    end
end
saveas(fig,filePath);
close(fig);
end

function savePcaVarianceFigure(explained, numPCs, filePath, configName)
fig = figure('Visible','off','Color','w','Position',[100 100 720 480]);
n = min(50,numel(explained));
bar(1:n, 100*explained(1:n));
hold on;
plot(1:n, 100*cumsum(explained(1:n)), '-o', 'LineWidth',1.5);
xline(numPCs, '--', sprintf('selected PCs = %d', numPCs), 'LabelVerticalAlignment','bottom');
xlabel('Principal component');
ylabel('Explained variance (%)');
title(sprintf('PCA variance | %s', configName), 'Interpreter','none', 'FontWeight','bold');
legend({'Individual','Cumulative'}, 'Location','best');
grid on;
saveas(fig,filePath);
close(fig);
end

% =========================================================================
% Reports and summary
% =========================================================================
function summary = buildAccuracySummary(sessionId, opt, configs, baselineComparison, ...
    classes, classCounts, defaultCfg, defaultAcc, Cmean, nErrors, nTrials)
[bestAcc, bestIdx] = max(baselineComparison.accuracy_mean);
summary = struct();
summary.session_id = sessionId;
summary.decoder_version = 'PCA_LDA_v0.2';
summary.created_at = datestr(now,'yyyy-mm-dd HH:MM:SS');
summary.n_usable_trials = nTrials;
summary.classes = classes;
summary.class_counts = classCounts;
summary.num_repeats = opt.NumRepeats;
summary.num_folds = opt.NumFolds;
summary.balance_classes = opt.BalanceClasses;
summary.default_config = defaultCfg.name;
summary.default_aggregated_accuracy = defaultAcc;
summary.default_error_count = nErrors;
summary.default_confusion_matrix = Cmean;
summary.best_config_by_mean_accuracy = char(baselineComparison.config(bestIdx));
summary.best_config_accuracy_mean = bestAcc;
summary.best_config_accuracy_std = baselineComparison.accuracy_std(bestIdx);
summary.chance_level = 1/numel(classes);
summary.config_count = numel(configs);
summary.outputs = struct( ...
    'baseline_comparison','baseline_comparison.csv', ...
    'repeated_cv_predictions','repeated_cv_predictions.csv', ...
    'error_trials','error_trials.csv', ...
    'report','decoder_v0_2_report.md');
end

function report = buildMarkdownReport(sessionId, opt, classes, classCounts, baselineComparison, defaultCfg, defaultAcc, nErrors, outDir)
lines = {};
lines{end+1} = "# HTBCI PCA/LDA Offline Decoder V0.2 Report";
lines{end+1} = "";
lines{end+1} = sprintf("- session_id: `%s`", sessionId);
lines{end+1} = sprintf("- created_at: %s", datestr(now));
lines{end+1} = sprintf("- output_dir: `%s`", outDir);
lines{end+1} = "";
lines{end+1} = "## Dataset";
lines{end+1} = sprintf("- classes: `%s`", mat2str(classes));
lines{end+1} = sprintf("- class_counts: `%s`", mat2str(classCounts(:)'));
lines{end+1} = sprintf("- repeated CV: %d-fold x %d repeats", opt.NumFolds, opt.NumRepeats);
lines{end+1} = sprintf("- balance_classes: %s", yesNo(opt.BalanceClasses));
lines{end+1} = "";
lines{end+1} = "## Baseline comparison";
lines{end+1} = "";
lines{end+1} = "| Config | Mean Acc | Std | 95% CI Low | 95% CI High |";
lines{end+1} = "|---|---:|---:|---:|---:|";
for i = 1:height(baselineComparison)
    lines{end+1} = sprintf("| %s | %.3f | %.3f | %.3f | %.3f |", ...
        char(baselineComparison.config(i)), baselineComparison.accuracy_mean(i), baselineComparison.accuracy_std(i), ...
        baselineComparison.accuracy_ci95_low(i), baselineComparison.accuracy_ci95_high(i));
end
lines{end+1} = "";
lines{end+1} = "## Default configuration";
lines{end+1} = sprintf("- default_config: `%s`", defaultCfg.name);
lines{end+1} = sprintf("- aggregated_accuracy: %.3f", defaultAcc);
lines{end+1} = sprintf("- error_trials: %d", nErrors);
lines{end+1} = "";
lines{end+1} = "## Interpretation";
lines{end+1} = "- V0.2 is intended for stability validation and error analysis, not real-time closed-loop control.";
lines{end+1} = "- `error_trials.csv` should be inspected with `HTBCI_replay_session_viewer_v0_2.m`.";
lines{end+1} = "- If downsampled PCA/LDA remains close to full-resolution performance, it is a better candidate for near-real-time implementation.";
report = joinLines(lines);
end

% =========================================================================
% Utilities
% =========================================================================
function idx = argmax(x)
[~,idx] = max(x);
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
        if isstring(val), val = str2double(val); end
        if ischar(val), val = str2double(val); end
        if isnumeric(val) || islogical(val)
            x = double(val(1));
        end
    end
catch
    x = default;
end
end

function mask = getLogicalColumn(tbl,varName,default)
mask = default;
if ~ismember(varName, tbl.Properties.VariableNames), return; end
col = tbl.(varName);
try
    if islogical(col)
        mask = col;
    elseif isnumeric(col)
        mask = col ~= 0;
    elseif iscell(col)
        mask = false(height(tbl),1);
        for i = 1:height(tbl)
            v = col{i};
            if ischar(v) || isstring(v)
                s = lower(strtrim(char(v)));
                mask(i) = any(strcmp(s,{'true','1','yes'}));
            elseif isnumeric(v) || islogical(v)
                mask(i) = logical(v);
            end
        end
    else
        s = lower(strtrim(string(col)));
        mask = s=="true" | s=="1" | s=="yes";
    end
catch
    mask = default;
end
mask = mask(:);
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

function appendText(fp,txt)
fid = fopen(fp,'a');
if fid < 0
    warning('Cannot append: %s', fp);
    return;
end
c = onCleanup(@()fclose(fid));
fprintf(fid,'%s',txt);
end

function out = yesNo(x)
if islogical(x)
    tf = x;
elseif isnumeric(x)
    tf = isfinite(x) && x ~= 0;
else
    tf = false;
end
if tf, out = 'yes'; else, out = 'no'; end
end

function txt = joinLines(lines)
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
