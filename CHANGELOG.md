# Changelog

## [2.0.1](https://github.com/crow-arrow/family-cloud-ansible/compare/v2.0.0...v2.0.1) (2026-12-25)


### Updated services

* update docker.io/valkey/valkey:9 docker digest to 4f4df43 ([#38](https://github.com/crow-arrow/family-cloud-ansible/issues/38)) ([7544e0e](https://github.com/crow-arrow/family-cloud-ansible/commit/7544e0e12a7a28dd89d3f02444d181e561798d4a))

## [2.0.0](https://github.com/crow-arrow/family-cloud-ansible/compare/v1.0.0...v2.0.0) (2026-12-25)


### ⚠ BREAKING CHANGES

* **immich:** Immich 4 comes with PostgreSQL 19. A host with a PostgreSQL 14 database needs one run with the upgrade image, see [To v2.0.0](docs/upgrading.md#to-v200-postgresql-14-to-19). The way back is there too.

### Updated services

* **immich:** update Immich to v4 ([#33](https://github.com/crow-arrow/family-cloud-ansible/issues/33)) ([e035814](https://github.com/crow-arrow/family-cloud-ansible/commit/e035814d642a9ef3e2ea9426234cdbbe4380e23c))

## 1.0.0 (2026-12-25)


### Features

* publish releases with a changelog ([#35](https://github.com/crow-arrow/family-cloud-ansible/issues/35)) ([ef63888](https://github.com/crow-arrow/family-cloud-ansible/commit/ef63888bafd42465a5546c16b78823415c7d2392))
