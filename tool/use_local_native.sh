#!/usr/bin/env bash
# Opt in to staged, pinned assets in a disposable CI checkout.
set -eu
cat >> pubspec.yaml <<'YAML'

hooks:
  user_defines:
    mssql_driver_with_native_tls:
      local_only: true
YAML
