# Changelog

All notable changes to this project are documented in this file. The format is
loosely based on [Keep a Changelog](https://keepachangelog.com/).

## [Unreleased]

### Added

- Tag-driven release of the production `app` and `web` images, with an
  end-to-end smoke test that also runs in CI.

### Security

- Updated Laravel, Symfony, Carbon and vulnerable npm build tools.

### Fixed

- The production image builds again: PHP 8.5 has OPcache built in, so it is no
  longer passed to `docker-php-ext-install`.
- The production image now includes `pcntl`, and the worker is stopped with
  SIGTERM, so a deployment lets the queue worker finish its job instead of
  killing it.

- Login lockout: a retry after a failed login returned a 500 on cache stores that
  serialize values (Redis, the `.env.example` default), because the lockout deadline
  was cached as a Carbon object that `serializable_classes => false` refuses to
  restore. The deadline is now stored as a Unix timestamp.
  A lockout value left in the cache by the old code is now ignored instead of failing
  the login for the hour it can linger.
