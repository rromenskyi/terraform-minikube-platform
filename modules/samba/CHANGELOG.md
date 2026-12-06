# Changelog

All notable changes to this module are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
the project itself follows [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- `async_writes` (default false): true keeps Samba's default async writes instead of `aio write size = 0` (faster writes; smbd may hold queued writes in memory, so give it a memory limit that covers them).

### Changed
- `aio write size = 0`: file WRITEs are processed inline (into the page cache). Slow async writes return the client's SMB2 credits in an interim response, so a fast client could queue writes without limit and smbd held them all in memory: a 3 GB copy to a slowly flushing volume pushed one smbd to 1.75 GB and the container was OOM-killed (Samba bug 15261).
- ServerContainers samba a3.24.4-s4.23.8-r0 (Alpine rebuild, Samba unchanged).
- ServerContainers samba a3.24.3-s4.23.8-r0 (Alpine rebuild, Samba unchanged).

### Fixed
- The seed refuses to run when its source holds no files: `rsync --delete` from an empty or missing old tree would wipe the volume.
- Clearing `seed` deadlocked the apply: Terraform deleted the seed claim (held by the running pod) before updating the Deployment that drops it. The Deployment now names the claim instead of referencing the resource, so both changes run at once. (A create-before-destroy fix tried first forced create-before-destroy onto everything the module depends on — `depends_on` reaches module.piraeus — and replacing a fixed-name StorageClass then failed with "already exists"; removed.)

### Added
- `vault_auth_role`: authenticate the password sync through an own VaultAuth with a narrow role instead of VSO's default.
- Initial module: Samba file server on a StorageClass volume, MetalLB L2
  address (`externalTrafficPolicy: Local`, no NodePorts), passwords from
  Vault via VSO, rsync seed from an existing hostPath tree, fast failover
  tolerations.
