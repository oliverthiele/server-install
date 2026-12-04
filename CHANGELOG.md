# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.8.0] — 2026-12-04

### Changed

- Frontend login: the installer asks for any number of login paths (one per site language, separated by spaces or
  commas) instead of exactly one German and one English path. They are saved as `TYPO3_LOGIN_PATHS`; a config file
  with the former `TYPO3_LOGIN_PATH_DE`/`_EN` is still read on resume. The fail2ban positive-control test checks
  every path
- fail2ban `ignoreip`: entries may be separated by commas as well as spaces. Each entry is checked as an IPv4/IPv6
  address with an optional CIDR prefix and asked for again when invalid; ranges larger than IPv4 `/24` or IPv6 `/64`
  need a confirmation

### Fixed

- Login paths were inserted unescaped into the nginx location regex and the fail2ban `failregex`: a `.` matched any
  character, and characters such as `?` or `(` broke the regex. Paths are now restricted to letters, digits and
  `. _ ~ / -`, escaped as literals, and a bare `/` (which would rate-limit the whole site) is rejected
- `typo3-security-filter.nginx`: the rule against `/Private/` also matched the query string and closed the connection
  (444) when the TYPO3 form editor opened a form stored in an extension
  (`formPersistenceIdentifier=EXT:my_extension/Resources/Private/Forms/…`). Behind Cloudflare this shows as error 520.
  The rule now checks the path only
- `bot-filter.nginx`: the empty User-Agent rule also closed requests the server sends to its own site (444). PDF
  libraries such as mPDF fetch images over HTTP without a User-Agent, so generated PDFs came out without images.
  Requests from `127.0.0.1` and `::1` are no longer blocked by the bot policy. Open `bin/bot-policy` and apply once
  to regenerate the snippet

## [1.7.0] — 2026-11-18

### Added

- Ask for the TYPO3 backend path (`BE.entryPoint`, TYPO3 v13+, default `/typo3`). It is saved for a resumed run,
  written to `additional.php` when it differs from the default, and used by `exploit-filter.nginx`,
  `restricted-areas-maps.nginx`, the fail2ban filter `nginx-4xx` and the backend URL in the installation summary.
  Before, all of them assumed `/typo3`, and a site with another backend path had to be adjusted by hand in each place

### Fixed

- `exploit-filter.nginx`: the rule against absolute URLs in query parameters (`xyz=https://…`) closed the connection
  (444) when the TYPO3 backend saved a record with an absolute `returnUrl`, e.g. file metadata edited from the file
  list. Behind Cloudflare this shows as error 520. The backend path is now exempt; the rule still applies to every
  other path. The exemption checks `$request_uri`, because the internal redirect to `/index.php` runs the server rules
  a second time with `$uri = /index.php`
- The fail2ban filter `nginx-4xx` matched every path that starts with `/typo3` as backend, including `/typo3temp/`;
  it now requires the backend path to end at `/`, `?` or a space

## [1.6.0] — 2026-11-03

### Added

- `bin/setup-apt-security-source.sh` and `addUbuntuSecuritySource()` in `lib/system.sh`: read the Ubuntu
  `<codename>-security` pocket from the official archive in addition to the provider mirror. Hetzner's mirror trailed
  Canonical by hours to more than a day for a critical security fix, which is the time a server stayed exposed. The
  entry (`/etc/apt/sources.list.d/ubuntu-security.sources`) is fitted to the system (codename, architecture, existing
  components, Ubuntu archive keyring) after the existing sources were inspected, is skipped when an official host
  already serves the pocket, and is rolled back if the apt test fails. A file of that name the installer did not write
  is left unchanged. `install.sh` runs it at the start of step 2
- The same script lists apt sources of the Ubuntu archive family without `Signed-By` (the Hetzner image ships its
  mirror entries that way, so `apt update` prints `Missing Signed-By` every time) and adds the Ubuntu archive keyring:
  `install.sh` asks first, the script needs `--fix-signed-by` or a `y` at the prompt. Third-party sources are never
  touched; files are backed up to `/var/backups/ServerInstall/<timestamp>/<original path>` (not next to the original:
  apt reads every file in `/etc/apt/sources.list.d/` and notes each name it does not know)
- Each change to the apt sources is tested before it stays: `apt-get update` shows no new problem, a simulated
  `apt-get -s dist-upgrade` works and, for `Signed-By`, the configured package sources are unchanged. A failed test
  restores every file

### Changed

- Brotli for nginx comes from the Ubuntu archive where it exists (`libnginx-mod-http-brotli-filter` and `-static`,
  24.04 and 26.04, universe) instead of a local `ngx_brotli` build. The packages depend on `nginx-abi-<version>`, so
  apt keeps module and nginx in step, and they link the system `libbrotli1` (main), so fixes in the Brotli library
  arrive with the security updates. A compiled module carries its own copy of the library and is never updated.
  22.04 has no package and keeps the compiled build. Existing servers are not converted yet

### Fixed

- `bin/tune-server.sh` now backs up the PHP-FPM pool files to `/var/backups/ServerInstall/<timestamp>/<original path>`
  instead of `<file>.bak.<timestamp>` next to them, like the apt source changes

## [1.5.0] — 2026-10-14

### Changed

- Replace the opt-in backend IP restriction with `restricted-areas-maps.nginx` (allowlist and path maps, http
  context, included in `nginx.conf`) and `restricted-areas.nginx` (server-level `return 404`). The check runs before
  any location is chosen, so it needs no PHP block of its own and no second `TYPO3_CONTEXT` to keep in sync, and the
  `location /typo3/` block in `typo3-rewrite.nginx` no longer has to be commented out. The backend path is one map
  entry, for projects that change `BE.entryPoint`. Migration: servers installed with an earlier version keep
  `backend-ip-restriction.nginx`; if it was enabled, move its addresses into `restricted-areas-maps.nginx`, include
  `restricted-areas.nginx` instead, and restore the `location /typo3/` block in `typo3-rewrite.nginx`

### Fixed

- The backend IP restriction left the install tool open through the frontend entry point (`/?__typo3_install`);
  it is now restricted together with the backend

### Removed

- `backend-ip-restriction.nginx` and `writeBackendIpRestrictionSnippet()`

## [1.4.2] — 2026-10-14

### Changed

- Move the probe patterns for WordPress, phpMyAdmin and dotfile paths (`wp-login.php`, `/.git/`, `/.env`, ...) out of
  the `nginx-sqli-lfi` jail into a new `nginx-recon-probe` jail that bans after 5 hits in 10 minutes for 1 hour
  instead of on the first hit for 24 hours. Security scanners and antivirus vendors request `/.git/HEAD` on every
  check; the first-hit ban made the site time out for them, so a stale malware or phishing listing could not be
  re-checked. `nginx-sqli-lfi` keeps the first-hit ban for SQL injection, LFI and XSS payloads. Existing servers pick
  up the change when `installFail2ban()` runs again

### Fixed

- `caching.nginx` answered `/robots.txt` with 404 when no physical file existed, so a TYPO3 static route for
  `robots.txt` in the site configuration never took effect. The location now falls back to `index.php`
- The cache-busting rewrite in `typo3-rewrite.nginx` did not cover `.xsl`, so the stylesheet of the TYPO3 XML
  sitemap (`Sitemap.<timestamp>.xsl`) returned 404 and browsers could not display the sitemap

## [1.4.1] — 2026-09-14

### Fixed

- `bin/tune-server.sh` wrote `innodb_buffer_pool_instances`, which MariaDB ignores since 10.5 and
  removed in 10.6 — every start logged a warning. The option is now only written for MariaDB < 10.5
- `secureMariaDB()` replaced the `unix_socket` authentication of `root@localhost` with a password,
  so Debian's `debian-start` (system table upgrade after package updates, crashed table check) failed
  with "Access denied" at every MariaDB start. Root now authenticates via `unix_socket` or password;
  servers secured by earlier versions are repaired when `secureMariaDB()` runs again
- `installSoftware()` tried to install `php8.5-opcache`, which does not exist — OPcache is compiled into
  PHP since 8.5. apt aborted with "Unable to locate package"; the package is now only requested for
  PHP < 8.5. `bin/add-php-version.sh` lists it as built in instead of "not available"

## [1.4.0] — 2026-09-11

### Added

- `bin/bot-policy/` — standalone whiptail TUI to manage nginx bot/crawler/search-engine rules per bot
  instead of hand-editing `bot-filter.nginx`. Four rules per bot: no restriction, block only the
  configured site-search URL(s) (e.g. to protect a Solr-backed TYPO3 search from high-volume crawlers
  like Bytespider without blocking the bot entirely), full block, or always-allow (monitoring/E2E
  tools). Built-in catalog of ~55 bots/crawlers/search engines with vendor info, info URL, and
  robots.txt/security-scanner metadata for informed decisions; customer-addable entries. Edits go to a
  draft first — `--activate` backs up the previous state, tests with `nginx -t`, and rolls back
  automatically on failure. `--report` produces a plain-text summary (draft or `--active`) for customer
  communication. Seeded from the previous hardcoded `botFilterMode` (production/staging) on first
  install; `writeBotFilterSnippet()` in `lib/nginx.sh` now delegates to it instead of writing a
  hardcoded snippet
- fail2ban setup with nginx rate limiting: SSH + nginx jails, custom filters for SQL injection/LFI/XSS,
  repeated 4xx responses, login rate-limit violations, and TYPO3 frontend logins; login paths and an
  `ignoreip` allowlist are prompted during installation
- `bin/setup-deploy-user.sh` — opt-in dedicated deploy user (own SSH login, `sudo -u www-data`, optional
  deactivation of the direct www-data SSH login); also offered at the end of `install.sh`
- Unattended security upgrades enabled during installation (`configureUnattendedUpgrades()`), automatic
  reboots explicitly disabled
- `backend-ip-restriction.nginx` snippet — opt-in IP allowlist for `/typo3/`, generated with the correct
  PHP-FPM socket, disabled by default (commented include, RFC 5737 example IPs)
- `bin/backup-database.sh` — local database dumps as a safety net against operator errors: schema of all
  tables, data of `sys_log` / `sys_history` / `cache_*` / sessions excluded, disk space check before each
  dump, 7-day retention, `--install-cron` for a 6-hour schedule; offered at the end of `install.sh`.
  Documentation makes the scope explicit: local dumps do not replace off-site backups
- `bin/migrate-php-repo.sh` — switch existing servers from `ppa:ondrej/php` to packages.sury.org
- Frontend login question in the installer: login rate limiting and the `typo3-fe-login` jail are only
  configured when the site has a frontend login; otherwise a placeholder snippet documents how to
  enable both later (nginx snippet + fail2ban jail)
- `bin/check-image-processing.sh` — health check for TYPO3 image processing: verifies the GFX
  processor from `settings.php` is actually installed, runs a real JPEG→WebP test conversion, checks
  PHP GD WebP support, and counts 0-byte `.webp` leftovers under fileadmin. Motivated by a live
  incident where a migrated `settings.php` referenced GraphicsMagick on a server that only has
  ImageMagick — every new image processing failed silently and plan2net/webp left empty `.webp`
  files that nginx served as broken images
- `bin/setup-www-data-deploy-key.sh` — opt-in outbound ed25519 key for `www-data`, for `git pull`
  against private repositories via `sudo -u www-data` (the deploy user's SSH agent is not forwarded
  into that session); idempotent, `--dry-run` supported, separate from `/var/www/.ssh/authorized_keys`

### Changed

- PHP repository for new installs switched from `ppa:ondrej/php` to packages.sury.org (successor
  repository, Launchpad builds discontinued)
- fail2ban: all nginx jails now set `port = http,https` — a web-scanner ban can no longer lock an IP out
  of SSH via the nftables default port fallback
- fail2ban `typo3-fe-login` filter only counts POST requests with status 200/403 — successful logins
  (302/303 redirect) are never counted towards a ban
- fail2ban SQLi/LFI filter matches case-insensitively (`UNION SELECT` in any casing) and bans immediately
  on reconnaissance probes for `wp-login.php`, `wp-admin/`, `xmlrpc.php`, `/.env`, `/.git/`, phpMyAdmin
- Bot filter prompt in the installer now explains in detail which bot categories are blocked in both
  modes, what is never blocked, and that the two modes only differ in AI crawler handling
- Node.js default raised from 22 to 24 (Active LTS; Node 22 enters maintenance mode in October 2026);
  the version is now selectable during installation and persisted as `NODE_VERSION` in the state config
- fail2ban `ignoreip` prompt now asks explicitly for static addresses only (company office with fixed
  IP, VPN server) and warns against dynamic home/mobile IPs — stale entries would whitelist strangers
  once the provider reassigns them
- `bin/add-php-version.sh` asks whether the CLI default (`update-alternatives`) should switch to the
  new version (default: yes). Declining, or running without a terminal, pins the previous CLI version.
  Previously the CLI was switched silently whenever packages.sury.org was used, contrary to the
  script's own description

### Fixed

- fail2ban custom filters never matched at runtime: fail2ban strips the detected timestamp from the log
  line before applying `failregex`, so the `\[[^\]]+\]` date pattern (one or more characters) silently
  matched nothing — all four custom jails (`nginx-sqli-lfi`, `nginx-4xx`, `nginx-login-ratelimit`,
  `typo3-fe-login`) were ineffective. Pattern changed to `\[[^\]]*\]`; `_testFail2banFilters()` now runs
  a positive-control test with synthetic attack lines so a non-matching filter is reported during install
- `nginx-4xx` filter banned legitimate users. Observed on a real install: 30× status 444 on a valid
  `fileadmin` image (blocked by the WordPress probe filter, see below), plus 401s (normal BasicAuth
  handshake) and 499s (client closed connection) counted towards the ban limit. The filter now counts
  only explicit signal codes — 403 (access denied) and 429 (rate limited) — instead of excluding an
  ever-growing list of noisy codes, and TYPO3 backend requests (`/typo3`) are excluded via
  `ignoreregex` because an open backend tab with an expired session produces repeated 403s via ajax
- WordPress probe filter in `typo3-security-filter.nginx` matched `wp-admin`/`wp-content`/… anywhere
  in the URI and blocked legitimate uploads whose filename contains a source URL (e.g.
  `fileadmin/_processed_/…httpwww.example.comwp-contentuploads….jpg`). Patterns are now anchored to
  path-segment boundaries (`/wp-content/…`, `/wp-login.php`)
- fileadmin responses were served without any cache headers (Lighthouse: "Use efficient cache
  lifetimes", Cache TTL "None"): the `^~ /fileadmin/` security location stops regex matching, so the
  caching rules from `caching.nginx` never applied there. The fileadmin block now contains nested
  cache locations (images 30 d with WebP delivery, fonts 1 y, media/PDF 7 d, SVG with CSP + 30 d);
  security rules keep precedence
- WebP variant delivery was dead configuration site-wide: the image location in `caching.nginx`
  matched before the WebP location in `typo3.nginx` (regex locations match in include order), so
  pre-generated `.webp` files were never served. WebP handling moved into the image location of
  `caching.nginx`; the dead location was removed
- State config mangled passwords containing `$` on resume: `saveConfig()` wrote values in double
  quotes, and `loadConfig()` re-reads the file via `source` — shell expansion turned a generated
  password like `…S*$kt` into `…S*`, so every consumer after a resume used a wrong value (observed:
  regenerated `.htpasswd` no longer matched the documented BasicAuth password). All values are now
  serialized shell-quoted via `printf %q`
- MariaDB tuning from `bin/tune-server.sh` never took effect: it was written to
  `/etc/mysql/mariadb.conf.d/99-tuning.conf`, but `!includedir` only reads files ending in `.cnf`, so
  MariaDB kept its defaults. The drop-in is now `99-tuning.cnf`; an existing `99-tuning.conf` is
  reported in the summary and removed when the tuning is applied
- `bin/add-php-version.sh` did not add the packages.sury.org repository on Ubuntu 26.04, so installing
  any version other than the distribution's PHP 8.5 (e.g. 8.4) failed at `apt install`

---

## [1.3.0] — 2026-06-25

### Added

- Ubuntu 26.04 LTS support
- TYPO3 v14 set as default installation option (still selectable: v12.4 LTS, v13.4 LTS, v14)
- `configureImageMagick()` function — writes explicit ImageMagick policy and configures it as
  TYPO3 GFX processor during dependency installation
- Document indexing tools installed by default:
  - `poppler-utils` (`pdftotext`, `pdfinfo`) — PDF full-text indexing for indexed_search and ke_search
  - `catdoc` (`catdoc`, `xls2csv`, `catppt`) — Word, Excel, PowerPoint text extraction for indexed_search
    and ke_search
  - `libimage-exiftool-perl` (`exiftool`) — IPTC / XMP / GPS metadata extraction from uploaded files
    for FAL / EXT:filemetadata

### Changed

- PHP memory limit raised from 256M to 512M
- PHP-FPM worker count: RAM estimate per worker raised; hard cap on `pm.max_children` added to
  prevent out-of-memory on servers with many cores
- TYPO3 site creation: full URL passed to `--create-site`; base rewritten to `/` post-setup to
  avoid hardcoded domain in site configuration

### Fixed

- Package compatibility on Ubuntu 26.04 (`libavif16` selected correctly)
- Shell quoting corrected in several places; PHP version display guarded against missing variables
- TYPO3 site base URL: relative base `'/'` is now set after setup to prevent domain lock-in
- Nginx bot filter overhauled: exploit patterns and TYPO3-specific attack signatures added

---

## [1.2.0] — 2026-05-19

### Added

- TYPO3 v14+ nginx rewrite snippet: `writeTypo3RewriteSnippet()` generates a version-specific
  `typo3-rewrite.nginx` — v14+ routes all backend/install requests through `index.php`; v12/v13
  preserves separate `typo3/index.php` and `install.php` routes

### Changed

- `plan2net/webp` re-enabled for TYPO3 v14 (compatible release now available)
- `typo3/coding-standards` pinned to `dev-main` until a stable release beyond `0.8.0` is tagged

### Fixed

- `defaultTableOptions` replaces deprecated `tableoptions` key in TYPO3 database configuration
  (required for TYPO3 v14, available since v12)
- `collation` key corrected (was `collate`) in DDEV database connection options

---

## [1.1.1] — 2026-04-27

### Fixed

- SC2155 shellcheck warning in `lib/nginx.sh`: declare and assign `scriptDirectoryNginx` separately

## [1.1.0] — 2026-04-27

### Added

- TYPO3 v14 LTS support (released 2026-04-21)
- `bin/add-php-version.sh`: install an additional PHP version alongside the existing one
- Optional HTTP Basic Authentication during installation (staging protection)
- TYPO3 version selection moved before PHP version selection to derive requirements correctly
- PHP settings centralized in `config/php-settings.sh`

### Changed

- Install log file renamed from `install-log-please-remove.log` to `install-log-please-remove.md`
  (file content uses Markdown syntax)
- Script directory paths use local variables instead of repeated `dirname` calls
- System requirements documentation aligned with TYPO3 official docs

### Fixed

- TYPO3 version corrected from `14.4` to `14.3` LTS
- Missing MOTD after SSH hardening: `PrintMotd no` added to delegate MOTD display to PAM

### Security

- Missing TYPO3-recommended Nginx deny rules added (`.git`, `.env`, composer files, etc.)
- `PrintMotd no` set explicitly in `sshd_config` to ensure PAM-managed dynamic MOTD is shown

---

## [1.0.1] — 2026-03-15

### Changed

- Redundant post-install summary block removed; admin real name input validation added

### Fixed

- Single quotes in admin email and real name escaped correctly in MariaDB `UPDATE` query

---

## [1.0.0] — 2026-03-14

Initial public release. A fully automated TYPO3 server installer for Ubuntu 20.04,
22.04, and 24.04 — from bare root server to a production-ready TYPO3 installation
in a single script run.

### Added

**Core installer**
- Interactive prompts for TYPO3 version (v12.4 LTS / v13.4 LTS), domain, admin email,
  admin real name, and bot filter mode
- Resume support: interrupted installations can be continued from the last completed step
  (`/root/.typo3-install-state`, `/root/.typo3-install-config`)
- Pre-flight checks: Ubuntu version, SSH keys, disk space, RAM, internet connectivity,
  port conflicts
- Colorized output with `warn` / `die` helpers; colors disabled automatically in
  non-terminal contexts (e.g. piped/logged output)

**System**
- Nginx compiled from source with Brotli dynamic module (matched to installed Nginx version)
- PHP 8.3 (Ubuntu default) or PHP 8.4 via ondrej/php PPA — selected interactively
- MariaDB, Redis, ImageMagick (with AVIF support via libheif1), Ghostscript, Node.js via nvm,
  Composer, Zsh + Oh My Zsh + zsh-syntax-highlighting
- AVIF shared library (`libavif16` / `libavif13`) installed before php-gd for full GD AVIF support
- Let's Encrypt Certbot with nginx plugin

**PHP**
- Optimized `php.ini` settings: memory, upload limits, OPcache, realpath cache
- php-redis installed via `apt` (PHP 8.4 + ondrej PPA) or `pecl` (PHP 8.3 without PPA)
- PHP-FPM config validated with `--test` before every restart

**Nginx**
- TYPO3-optimized site config with FastCGI caching headers, security headers, gzip + Brotli
- Strict CSP for `/fileadmin/` (`default-src 'none'`) to prevent execution of uploaded files;
  recycler block nested inside the fileadmin location
- Bot filter with two modes: staging (block all AI crawlers) and production (block abusive
  bots, allow ChatGPT, Claude, Perplexity, Gemini; Bytespider always blocked)
- Dynamic PHP-FPM socket path (`php${version}-fpm.sock`)
- `TYPO3_CONTEXT` auto-detected from nginx config in Zsh shell profile

**Security**
- SSH hardening (non-interactive): password auth disabled, X11 off, MaxAuthTries 3,
  LoginGraceTime 30s — skipped silently if no authorized_keys are present
- `bin/harden-ssh.sh`: interactive SSH port change (default: 222), UFW rule added
  automatically; Hetzner QEMU Guest Agent compatibility preserved
- SSL/TLS: TLS 1.2/1.3, ECDHE-only ciphers, `ssl_ecdh_curve X25519:secp384r1:secp256r1`
  for SSL Labs Key Exchange 100; HSTS kept commented with explanation (risky on shared subdomains)
- MariaDB hardened: random root password in `/root/.my.cnf` (mode 600), anonymous users
  removed, remote root login disabled
- Redis secured with `requirepass`; password stored in `.env`
- Kernel hardening: connection queues, TIME_WAIT reuse, SYN flood protection

**TYPO3**
- Automated setup via native `typo3 setup` CLI (available since v12.4, no typo3_console required)
- Graceful fallback: if automated setup fails, `FIRST_INSTALL` is kept and the web wizard
  is available; retry command shown
- `config/system/additional.php` with full `.env` integration (vlucas/phpdotenv):
  DB credentials, encryption key, Install Tool password (argon2id hash), Redis password,
  SMTP, mail defaults, trusted hosts pattern
- Separate `.env.development` and `.env.staging` support
- ImageMagick explicitly configured as GFX processor (supports AVIF; GraphicsMagick does not)
- Redis cache backends pre-configured for `pages` and `pagesection` caches
- DDEV override block in `additional.php` for local development
- `BE.installToolPassword` set from `.env` in `additional.php` — single source of truth,
  independent of `settings.php`
- Scheduler cronjob (`/etc/cron.d/typo3-scheduler`) with dynamic `TYPO3_CONTEXT` from nginx
- Admin user email and real name set in `be_users` after successful setup
- System extensions installed: adminpanel, lowlevel, redirects, recycler, workspaces,
  linkvalidator, reports, opendocs, scheduler
- `helhum/typo3-console` installed for CLI tasks (database:updateschema, etc.)
- `plan2net/webp` installed for WebP image conversion
- Dev dependencies: typo3/coding-standards, ssch/typo3-rector
- Local Composer repository (`packages/`) pre-configured for sitepackage development
- Zsh aliases for `typo3` and `typo3cms` CLI commands

**Password generation**
- 20-character cryptographically secure passwords via `/dev/urandom` with rejection sampling
  (no modulo bias); guarantees at least one uppercase, lowercase, digit, and symbol —
  satisfies TYPO3's default password policy

**Resource tuning (`bin/tune-server.sh`)**
- Calculates optimal PHP-FPM worker count and MariaDB buffer pool based on available RAM and CPU
- `--dry-run` mode shows recommendations without applying them
- PHP-FPM pool config updated in place (backup created before each run)
- MariaDB tuning written as clean drop-in (`/etc/mysql/mariadb.conf.d/99-tuning.conf`)
- pm.* constraint assertion to catch invalid calculated values
- Config validated with `--test` before PHP-FPM restart

**Post-install**
- Credentials written to `/var/www/typo3/install-log-please-remove.md` (mode 600, www-data only)
- Colorized "INSTALLATION COMPLETE" summary with all credentials and numbered next steps
- ShellCheck CI workflow (GitHub Actions)

[1.8.0]: https://github.com/oliverthiele/server-install/compare/v1.7.0...v1.8.0
[1.7.0]: https://github.com/oliverthiele/server-install/compare/v1.6.0...v1.7.0
[1.6.0]: https://github.com/oliverthiele/server-install/compare/v1.5.0...v1.6.0
[1.5.0]: https://github.com/oliverthiele/server-install/compare/v1.4.2...v1.5.0
[1.4.2]: https://github.com/oliverthiele/server-install/compare/v1.4.1...v1.4.2
[1.4.1]: https://github.com/oliverthiele/server-install/compare/v1.4.0...v1.4.1
[1.4.0]: https://github.com/oliverthiele/server-install/compare/v1.3.0...v1.4.0
[1.3.0]: https://github.com/oliverthiele/server-install/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/oliverthiele/server-install/compare/v1.1.1...v1.2.0
[1.1.1]: https://github.com/oliverthiele/server-install/compare/v1.1.0...v1.1.1
[1.1.0]: https://github.com/oliverthiele/server-install/compare/v1.0.1...v1.1.0
[1.0.1]: https://github.com/oliverthiele/server-install/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/oliverthiele/server-install/releases/tag/v1.0.0