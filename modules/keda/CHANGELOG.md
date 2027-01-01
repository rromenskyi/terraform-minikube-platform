# Changelog

All notable changes to this module are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
the project itself follows [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Security
- KEDA chart 2.21.2 (was 2.21.0): GHSA-g2j2-cwr8-7p65, GHSA-cq2x-jhr2-mfr4, GHSA-3873-j865-m24m. A MySQL trigger with `allowAllFiles=true` is now rejected.

### Added
- Initial module: KEDA chart 2.21.0 (operator, metrics API server,
  admission webhooks) in its own namespace, with optional node selector
  and tolerations.
