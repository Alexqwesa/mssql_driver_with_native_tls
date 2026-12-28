# Reporting security issues

Use the private vulnerability reporting option under Security in the
GitHub repository when available. If it is unavailable, ask the maintainer
for a private contact channel without disclosing details publicly.

Include the driver version, operating system, architecture and impact.
Use synthetic data. Remove credentials, database contents and private
hostnames from diagnostics.

## Maintaining releases

Review Dart and GitHub Actions dependency updates weekly. Check the OpenSSL
3.5 release notes for security patches, update the source digest in
`native/openssl.sha256`, the CMake minimum and third-party notices together,
and rebuild all native helpers through the release workflow.

The native release must include the helper checksums, attestations and
CycloneDX inventory. Verify the package dry run and the integration tests
before publishing. Keep old release assets immutable.
