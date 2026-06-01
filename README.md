# SingularHub / HTBCI

Hantong standard **HTBCI** pipeline for offline analysis of Caltech **rt_fUS_BMI** data.

## Pipeline

1. `HTBCI_convert_caltech_to_session_v0_6.m` — convert raw `.mat` to standard session package
2. `HTBCI_decoder_pca_lda_v0_2_2.m` — PCA/LDA offline decoder (repeated CV)
3. `HTBCI_replay_session_viewer_v0_2.m` — GUI replay viewer
4. `HTBCI_error_trial_replay_helper_v0_2.m` — error-trial review helper

## Quick start

```matlab
cd('E:\SingularHub');
addpath(pwd);

sessionDir = HTBCI_convert_caltech_to_session_v0_6( ...
    'rt_fUS_data_S1_R1.mat', 'HTBCI_sessions');

results = HTBCI_decoder_pca_lda_v0_2_2_1(sessionDir);
HTBCI_replay_session_viewer_v0_2(sessionDir);
```

## Data not in Git

Large raw/processed files are excluded via `.gitignore`:

- `*.mat` (raw Caltech fUS data, ~GB each)
- `HTBCI_sessions/` (generated outputs, reproducible from scripts)

Place raw files locally before running the converter.

## Documentation

See the `.docx` files in the repo root for session package specification, decoder design, and replay viewer usage.
