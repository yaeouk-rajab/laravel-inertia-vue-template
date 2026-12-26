# Changelog

All notable changes to this project are documented in this file. The format is
loosely based on [Keep a Changelog](https://keepachangelog.com/).

## [Unreleased]

### Added

- Tag-driven release of the production `app` and `web` images, with an
  end-to-end smoke test that also runs in CI.

### Security

- Updated Laravel, Symfony, Carbon and vulnerable npm build tools.

### Changed

- Upgraded Inertia from 1 to 3 (`inertiajs/inertia-laravel` and
  `@inertiajs/vue3`), and removed `axios`, which nothing uses any more. The page title tag is now
  `<title data-inertia>`, and `config/inertia.php` points at `js/Pages`.

### Fixed

- The Docker images build again: they had moved to PHP 8.5, which Inertia 1 does
  not support and which has OPcache built in. CI now tests PHP 8.5 too.
- The production image now includes `pcntl`, and the worker is stopped with
  SIGTERM, so a deployment lets the queue worker finish its job instead of
  killing it.

- Login lockout: a retry after a failed login returned a 500 on cache stores that
  serialize values (Redis, the `.env.example` default), because the lockout deadline
  was cached as a Carbon object that `serializable_classes => false` refuses to
  restore. The deadline is now stored as a Unix timestamp.
  A lockout value left in the cache by the old code is now ignored instead of failing
  the login for the hour it can linger.
