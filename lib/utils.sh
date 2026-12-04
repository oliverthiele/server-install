#!/bin/bash

# Utility functions for TYPO3 installation script

# Colors — only when stdout is a terminal (no escape codes in piped/logged output)
if [ -t 1 ]; then
  COLOR_RED='\033[0;31m'
  COLOR_YELLOW='\033[1;33m'
  COLOR_GREEN='\033[0;32m'
  COLOR_CYAN='\033[0;36m'
  COLOR_BOLD='\033[1m'
  COLOR_NC='\033[0m'
else
  COLOR_RED=''
  COLOR_YELLOW=''
  COLOR_GREEN=''
  COLOR_CYAN=''
  COLOR_BOLD=''
  COLOR_NC=''
fi
export COLOR_RED COLOR_YELLOW COLOR_GREEN COLOR_CYAN COLOR_BOLD COLOR_NC

# Print a yellow warning. Use for recoverable issues where installation continues.
# Usage: warn "message"  –or–  some_command || warn "message"
warn() {
  echo -e "${COLOR_YELLOW}WARN${COLOR_NC} $*"
}
export -f warn

generatePassword() {
  # Uses /dev/urandom via openssl for cryptographically secure randomness.
  # Rejection sampling avoids modulo bias when mapping bytes to charset indices.
  # Guarantees at least one uppercase, lowercase, digit, and symbol —
  # required by TYPO3's default password policy.
  local charset='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+-*!@$%_'
  local upper='ABCDEFGHIJKLMNOPQRSTUVWXYZ'
  local lower='abcdefghijklmnopqrstuvwxyz'
  local digits='0123456789'
  local symbols='+-*!@$%_'
  local target_length=20
  local password=""

  # Helper: pick one random character from a given charset using rejection sampling
  _pick_one() {
    local chars="$1"
    local len=${#chars}
    local threshold=$(( (256 / len) * len ))
    local result=""
    while [ -z "${result}" ]; do
      local hex; hex=$(openssl rand -hex 1)
      local dec=$(( 16#${hex} ))
      if [ ${dec} -lt ${threshold} ]; then
        result="${chars:$(( dec % len )):1}"
      fi
    done
    echo "${result}"
  }

  # Guarantee one character from each required class (positions 0–3)
  local guaranteed
  guaranteed="$(_pick_one "${upper}")$(_pick_one "${lower}")$(_pick_one "${digits}")$(_pick_one "${symbols}")"

  # Fill remaining positions from the full charset
  local charset_length=${#charset}
  local rejection_threshold=$(( (256 / charset_length) * charset_length ))
  local fill=""
  while [ ${#fill} -lt $(( target_length - 4 )) ]; do
    local hex_byte; hex_byte=$(openssl rand -hex 1)
    local decimal=$(( 16#${hex_byte} ))
    if [ ${decimal} -lt ${rejection_threshold} ]; then
      fill+="${charset:$(( decimal % charset_length )):1}"
    fi
  done

  # Shuffle guaranteed + fill characters together
  password=$(echo "${guaranteed}${fill}" | fold -w1 | shuf | tr -d '\n')

  echo "${password}"
}

cleanup() {
  echo "Cleanup complete."
}

# Exit with a red error message. Use for unrecoverable failures.
# Usage: some_command || die "Human-readable error message"
die() {
  echo ""
  echo -e "${COLOR_RED}${COLOR_BOLD}ERROR:${COLOR_NC} $*" >&2
  echo    "       Installation aborted. Fix the issue above and re-run — the installer will resume from the last completed step." >&2
  exit 1
}
export -f die

checkPrerequisites() {
  local errors=0
  local warnings=0

  # Display helpers — inline to avoid polluting global function namespace
  _pf_pass() { echo -e "  ${COLOR_GREEN}✓${COLOR_NC} $*"; }
  _pf_warn() { echo -e "  ${COLOR_YELLOW}!${COLOR_NC} $*"; warnings=$((warnings + 1)); }
  _pf_fail() { echo -e "  ${COLOR_RED}✗${COLOR_NC} $*"; errors=$((errors + 1)); }

  echo -e "${COLOR_CYAN}${COLOR_BOLD}Pre-flight checks${COLOR_NC}"
  echo    "───────────────────────────────────────────────────────────────"

  # ── 1. Ubuntu version ────────────────────────────────────────────────────────
  local ubuntu_version
  ubuntu_version=$(lsb_release -rs 2>/dev/null || echo "unknown")
  case "${ubuntu_version}" in
    26.04|24.04|22.04) _pf_pass "Ubuntu ${ubuntu_version} supported" ;;
    20.04)       _pf_warn "Ubuntu 20.04 reached end-of-life (April 2025) — use 22.04 or 24.04 for production" ;;
    *)           _pf_fail "Ubuntu ${ubuntu_version} not supported (supported: 20.04, 22.04, 24.04, 26.04)" ;;
  esac

  # ── 2. SSH authorized_keys ───────────────────────────────────────────────────
  local key_count=0
  if [ -f /root/.ssh/authorized_keys ] && [ -s /root/.ssh/authorized_keys ]; then
    key_count=$(grep -cE "^(ssh-|ecdsa-|sk-)" /root/.ssh/authorized_keys 2>/dev/null || echo 0)
  fi
  if [ "${key_count}" -gt 0 ]; then
    _pf_pass "SSH authorized_keys: ${key_count} key(s) found"
  else
    _pf_warn "No SSH public keys in /root/.ssh/authorized_keys — SSH hardening will skip disabling password auth (security risk)"
  fi

  # ── 3. Free disk space ───────────────────────────────────────────────────────
  local free_gb
  free_gb=$(df / --output=avail -BG 2>/dev/null | tail -1 | tr -d 'G ')
  if [ "${free_gb:-0}" -ge 4 ]; then
    _pf_pass "Disk space: ${free_gb} GB free on /"
  elif [ "${free_gb:-0}" -ge 2 ]; then
    _pf_warn "Disk space: ${free_gb} GB free — 4+ GB recommended (TYPO3 + packages; Brotli build on 20.04/22.04)"
  else
    _pf_fail "Disk space: ${free_gb:-?} GB free — at least 2 GB required"
  fi

  # ── 4. RAM ───────────────────────────────────────────────────────────────────
  local ram_mb
  ram_mb=$(free -m 2>/dev/null | awk '/^Mem:/ {print $2}')
  if [ "${ram_mb:-0}" -ge 2048 ]; then
    _pf_pass "RAM: ${ram_mb} MB"
  elif [ "${ram_mb:-0}" -ge 1024 ]; then
    _pf_warn "RAM: ${ram_mb} MB — 2+ GB recommended; PHP-FPM worker count will be limited"
  else
    _pf_warn "RAM: ${ram_mb:-?} MB — very limited; installation may succeed but performance will be poor"
  fi

  # ── 5. Internet connectivity ─────────────────────────────────────────────────
  if getent hosts archive.ubuntu.com > /dev/null 2>&1; then
    _pf_pass "Internet: DNS resolves (archive.ubuntu.com)"
  else
    _pf_fail "Internet: no connectivity or DNS failure — required for apt, Composer, and (on 20.04/22.04) the Brotli source download"
  fi

  # ── 6. Conflicting web server ────────────────────────────────────────────────
  if systemctl is-active apache2 > /dev/null 2>&1; then
    _pf_fail "Apache2 is running — conflicts with Nginx on ports 80/443 (stop or uninstall first)"
  elif dpkg -s apache2 > /dev/null 2>&1; then
    _pf_warn "Apache2 is installed but not running — may conflict if started later"
  else
    _pf_pass "No Apache2 conflict"
  fi

  if systemctl is-active nginx > /dev/null 2>&1; then
    local active_sites
    active_sites=$(find /etc/nginx/sites-enabled/ -maxdepth 1 -mindepth 1 2>/dev/null | wc -l)
    if [ "${active_sites}" -gt 0 ]; then
      _pf_warn "Nginx is running with ${active_sites} active site(s) — this installer will overwrite the site configuration"
    else
      _pf_pass "Nginx running (no active site configs)"
    fi
  else
    _pf_pass "No conflicting Nginx site configuration"
  fi

  # ── 7. Port conflicts ────────────────────────────────────────────────────────
  if ss -tlnp 2>/dev/null | grep -qE '\*:80\b|0\.0\.0\.0:80\b|\[::\]:80\b'; then
    _pf_warn "Port 80 is already in use — check: ss -tlnp | grep ':80'"
  fi
  if ss -tlnp 2>/dev/null | grep -qE '\*:443\b|0\.0\.0\.0:443\b|\[::\]:443\b'; then
    _pf_warn "Port 443 is already in use — check: ss -tlnp | grep ':443'"
  fi

  # ── Summary ──────────────────────────────────────────────────────────────────
  echo "───────────────────────────────────────────────────────────────"

  if [ "${errors}" -gt 0 ]; then
    echo -e "${COLOR_RED}${COLOR_BOLD}${errors} check(s) failed — fix the issues above before running the installer.${COLOR_NC}"
    exit 1
  elif [ "${warnings}" -gt 0 ]; then
    echo -e "${COLOR_YELLOW}${warnings} warning(s) — review above.${COLOR_NC}"
    echo ""
    read -rp "Continue anyway? [y/N] " _pf_confirm
    if [[ ! "${_pf_confirm}" =~ ^([yY][eE][sS]|[yY])$ ]]; then
      echo "Aborted."
      exit 0
    fi
  else
    echo -e "${COLOR_GREEN}${COLOR_BOLD}All checks passed.${COLOR_NC}"
  fi
  echo ""
}

getUbuntuVersionAndSetPhpVersion() {
  ubuntuVersion=$(lsb_release -rs)
  echo "Ubuntu: ${ubuntuVersion}"

  # Determine Ubuntu default PHP version
  case "${ubuntuVersion}" in
  '26.04') defaultPhpVersion='8.5' ;;
  '24.04') defaultPhpVersion='8.3' ;;
  '22.04') defaultPhpVersion='8.1' ;;
  '20.04') defaultPhpVersion='7.4' ;;
  *)
    die "Unsupported Ubuntu version: ${ubuntuVersion} — supported: 20.04, 22.04, 24.04, 26.04"
    ;;
  esac

  # Use recommended version from TYPO3 requirements if available, otherwise Ubuntu default
  local recommendedPhpVersion="${TYPO3_PHP_RECOMMENDED:-${defaultPhpVersion}}"

  echo "---------------------------------------"
  echo "PHP version selection"
  if [[ -n "${TYPO3_PHP_RECOMMENDED:-}" && -n "${TYPO3_PHP_MIN:-}" && -n "${TYPO3_PHP_MAX:-}" ]]; then
    echo "  Recommended for TYPO3 v${typo3MajorVersion}: PHP ${TYPO3_PHP_RECOMMENDED}"
    echo "  Supported range: PHP ${TYPO3_PHP_MIN} – ${TYPO3_PHP_MAX}"
  fi
  echo ""

  if [[ "${ubuntuVersion}" == "24.04" ]]; then
    echo "  1) PHP ${defaultPhpVersion} (Ubuntu default repository)"
    echo "  2) PHP 8.4 (requires packages.sury.org repository)"
    if [[ "${recommendedPhpVersion}" == "8.4" ]]; then
      read -rp "Option [2]: " phpChoice
    else
      read -rp "Option [1]: " phpChoice
    fi

    case "${phpChoice}" in
    1)
      phpVersion="${defaultPhpVersion}"
      requiresPhpPpa='false'
      ;;
    *)
      phpVersion='8.4'
      requiresPhpPpa='true'
      ;;
    esac
  elif [[ "${ubuntuVersion}" == "26.04" ]]; then
    # On Ubuntu 26.04, the minimum installable PHP is 8.4 (via packages.sury.org).
    # TYPO3 versions that require PHP max < 8.4 are not supported.
    if [[ -n "${TYPO3_PHP_MAX:-}" ]]; then
      if [[ "$(echo "8.4 ${TYPO3_PHP_MAX}" | awk '{print ($1 > $2)}')" == "1" ]]; then
        die "TYPO3 v${typo3MajorVersion} supports PHP up to ${TYPO3_PHP_MAX} — not compatible with Ubuntu 26.04 (minimum available: PHP 8.4). Use Ubuntu 24.04 for TYPO3 v${typo3MajorVersion}."
      fi
    fi

    echo "  1) PHP ${defaultPhpVersion} (Ubuntu default repository, no extra repository required)"
    echo "  2) PHP 8.4 (requires packages.sury.org repository)"
    read -rp "Option [1]: " phpChoice

    case "${phpChoice}" in
    2)
      phpVersion='8.4'
      requiresPhpPpa='true'
      ;;
    *)
      phpVersion="${defaultPhpVersion}"
      requiresPhpPpa='false'
      ;;
    esac
  else
    phpVersion="${defaultPhpVersion}"
    requiresPhpPpa='false'
  fi

  # Warn if selected version is below the recommended threshold
  if [[ -n "${TYPO3_PHP_WARN_BELOW:-}" ]]; then
    if [[ "$(echo "${phpVersion} ${TYPO3_PHP_WARN_BELOW}" | awk '{print ($1 < $2)}')" == "1" ]]; then
      echo ""
      echo -e "${COLOR_YELLOW}${COLOR_BOLD}WARN PHP ${phpVersion} is below the recommended minimum (${TYPO3_PHP_WARN_BELOW}).${COLOR_NC}"
      echo -e "     ${TYPO3_PHP_WARN_MSG}"
      echo ""
      read -rp "Continue with PHP ${phpVersion} anyway? [y/N] " warnConfirm
      if [[ ! "${warnConfirm}" =~ ^([yY][eE][sS]|[yY])$ ]]; then
        echo "Aborted. Re-run the installer and select PHP ${TYPO3_PHP_RECOMMENDED}."
        exit 0
      fi
    fi
  fi

  pathToPhpIni="/etc/php/${phpVersion}/fpm/php.ini"
  echo "PHP Version: ${phpVersion}"
  echo "Path to php.ini: ${pathToPhpIni}"

  export ubuntuVersion phpVersion pathToPhpIni requiresPhpPpa
}

confirmInstallation() {
  read -rp "Install TYPO3 in '${composerDirectory}' with PHP ${phpVersion}. Is this correct [y/N] " response
  case "$response" in
  [yY][eE][sS] | [yY])
    echo "Start the installation"
    ;;
  *)
    echo "Installation cancelled by user. Exiting..."
    exit
    ;;
  esac
}
# Turn a comma- and/or whitespace-separated list into a single-space-separated one.
# Usage: normalizeList " a, b,,c  d " → "a b c d"
normalizeList() {
  echo "$1" | tr ',\t' '  ' | tr -s ' ' | sed -e 's/^ //' -e 's/ $//'
}

# A TYPO3 frontend login path as accepted by the installer: starts with "/", only
# characters that are safe unquoted in an nginx location regex and in a fail2ban
# failregex. "%" is excluded because fail2ban treats it as interpolation.
# A bare "/" is rejected: as a prefix it would rate-limit the whole site.
isValidLoginPath() {
  [[ "$1" =~ ^/[A-Za-z0-9._~-][A-Za-z0-9._~/-]*$ ]]
}

# Escape a value for use as a literal inside a PCRE (nginx) or Python (fail2ban) regex.
escapeRegex() {
  # shellcheck disable=SC2016
  printf '%s' "$1" | sed -e 's/[][\.*^$?+(){}|]/\\&/g'
}

# Build the regex alternation "a|b|c" from a space-separated list of login paths,
# each path escaped as a literal.
loginPathsRegexAlternation() {
  local path alternation=''
  for path in $1; do
    alternation="${alternation:+${alternation}|}$(escapeRegex "${path}")"
  done
  echo "${alternation}"
}

_isValidIpv4Address() {
  local address="$1" octet
  [[ "${address}" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]] || return 1
  local IFS='.'
  for octet in ${address}; do
    (( 10#${octet} <= 255 )) || return 1
  done
  return 0
}

_isValidIpv6Address() {
  local address="$1" group groupCount=0
  [[ "${address}" =~ ^[0-9a-fA-F:]+$ ]] || return 1
  [[ "${address}" == *:::* ]] && return 1
  # A single leading or trailing colon is invalid; "::" is allowed at either end
  [[ "${address}" == :* && "${address}" != ::* ]] && return 1
  [[ "${address}" == *: && "${address}" != *:: ]] && return 1
  local IFS=':'
  for group in ${address}; do
    [[ -z "${group}" ]] && continue
    (( ${#group} <= 4 )) || return 1
    groupCount=$((groupCount + 1))
  done
  if [[ "${address}" == *::* ]]; then
    # At most one "::", which stands for at least one zero group
    local withoutCompression="${address/::/}"
    [[ "${withoutCompression}" == *::* ]] && return 1
    (( groupCount <= 7 ))
  else
    (( groupCount == 8 ))
  fi
}

# Validate one fail2ban ignoreip entry: an IPv4 or IPv6 address, optionally with a
# CIDR prefix (/0–32 or /0–128). Hostnames are rejected on purpose — only static
# addresses belong in ignoreip.
# Returns 0 = valid, 1 = invalid, 2 = valid but a broad range (IPv4 < /24, IPv6 < /64).
validateIgnoreIpEntry() {
  local entry="$1" address prefix=''
  address="${entry%%/*}"
  if [[ "${entry}" == */* ]]; then
    prefix="${entry#*/}"
    [[ "${prefix}" =~ ^[0-9]{1,3}$ ]] || return 1
    prefix=$((10#${prefix}))
  fi

  if _isValidIpv4Address "${address}"; then
    [[ -z "${prefix}" ]] && return 0
    (( prefix <= 32 )) || return 1
    (( prefix < 24 )) && return 2
    return 0
  fi

  if _isValidIpv6Address "${address}"; then
    [[ -z "${prefix}" ]] && return 0
    (( prefix <= 128 )) || return 1
    (( prefix < 64 )) && return 2
    return 0
  fi

  return 1
}
