#!/bin/bash

# Configuration variables and version selection

SCRIPT_DIR_CONFIG="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Default paths
wwwRoot='/var/www/'
composerDirectory="${wwwRoot}typo3/"
typo3PublicDirectory="${composerDirectory}public/"

selectTypo3Version() {
  echo "Select the TYPO3 version to be installed:"
  echo "  1) TYPO3 v12.4 LTS"
  echo "  2) TYPO3 v13.4 LTS"
  echo "  3) TYPO3 v14.3 LTS (default)"
  read -rp 'Option [3]: ' typo3Option

  case ${typo3Option} in
  1)
    typo3Version='^12.4'
    typo3MajorVersion='12'
    ;;
  2)
    typo3Version='^13.4'
    typo3MajorVersion='13'
    ;;
  *)
    typo3Version='^14.3'
    typo3MajorVersion='14'
    ;;
  esac

  echo "TYPO3 Version ${typo3Version}"
  echo ""

  # Load PHP requirements for the selected TYPO3 version
  local requirementsFile="${SCRIPT_DIR_CONFIG}/../config/requirements/typo3-v${typo3MajorVersion}.sh"
  if [ -f "${requirementsFile}" ]; then
    # shellcheck source=../config/requirements/typo3-v13.sh
    source "${requirementsFile}"
  else
    warn "No requirements file found for TYPO3 v${typo3MajorVersion} — PHP version selection will use defaults"
  fi

  export typo3Version typo3MajorVersion
  export TYPO3_PHP_MIN TYPO3_PHP_MAX TYPO3_PHP_RECOMMENDED TYPO3_PHP_WARN_BELOW TYPO3_PHP_WARN_MSG
}

setVariables() {
  # Set paths (same structure for v12 and v13)
  pathSettings="${composerDirectory}config/system/"
  pathAdditionalSettings="${pathSettings}additional.php"
  typo3CliName='typo3'

  systemPass=$(generatePassword)
  echo "System Password: ${systemPass}"
  echo ""

  # Domain configuration
  echo "---------------------------------------"
  read -rp 'Enter domain (e.g., example.com) or leave empty for IP-based setup: ' serverDomain
  if [[ -z "${serverDomain}" ]]; then
    serverDomain="_"
    echo "Using IP-based setup (no domain)"
  else
    echo "Domain: ${serverDomain}"
  fi
  echo ""

  # TYPO3 backend path (BE.entryPoint, configurable since TYPO3 v13)
  echo "---------------------------------------"
  if [ "${typo3MajorVersion}" -ge 13 ]; then
    echo "TYPO3 backend path (BE.entryPoint). /typo3 is the TYPO3 default; another"
    echo "path keeps the backend off the URL every scanner tries first."
    echo "The nginx filters, the backend IP allowlist and fail2ban are written for"
    echo "this path — a later change has to be made in all of them."
    while true; do
      read -rp 'Backend path [/typo3]: ' input
      backendPath="/${input#/}"
      backendPath="${backendPath%/}"
      backendPath="${backendPath:-/typo3}"
      if [[ ! "${backendPath}" =~ ^/[a-z0-9_-]+$ ]]; then
        echo "Invalid path: one segment of lowercase letters, digits, - and _ (e.g. /backend)."
      elif [[ "${backendPath}" =~ ^/(fileadmin|typo3conf|typo3temp|uploads|_assets)$ ]]; then
        echo "${backendPath} is used by TYPO3 itself — choose another path."
      else
        break
      fi
    done
  else
    backendPath='/typo3'
    echo "TYPO3 v12: the backend path is fixed to /typo3."
  fi
  echo "Backend path: ${backendPath}"
  echo ""

  # Administrator Email
  echo "---------------------------------------"
  read -rp 'Enter administrator email (for Certbot and TYPO3 backend user): ' adminEmail
  while [[ ! "${adminEmail}" =~ ^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]]; do
    echo "Invalid email format!"
    read -rp 'Enter administrator email: ' adminEmail
  done
  echo "Admin Email: ${adminEmail}"
  echo ""

  # TYPO3 backend admin real name (stored in be_users.realName)
  echo "---------------------------------------"
  while true; do
    read -rp 'Enter TYPO3 admin real name (e.g. "Jane Doe") [leave empty to skip]: ' adminRealName
    if [[ -z "${adminRealName}" ]]; then
      break
    elif [[ ${#adminRealName} -gt 80 ]]; then
      echo "Name too long (max 80 characters)."
    elif [[ ! "${adminRealName}" =~ ^[[:print:]]+$ ]]; then
      echo "Name contains invalid characters."
    else
      break
    fi
  done
  echo ""

  # Bot filter mode
  echo "---------------------------------------"
  echo "Nginx bot filter — blocks unwanted crawlers by User-Agent (HTTP 444, connection dropped)."
  echo ""
  echo "Blocked in BOTH modes:"
  echo "  - SEO/marketing scrapers that harvest data commercially without bringing"
  echo "    visitors (AhrefsBot, SemrushBot, MJ12bot, DotBot, ...)"
  echo "  - Search engines without relevant traffic for most DE/EU sites"
  echo "    (Baidu, Sogou, Yandex, PetalBot, Amazonbot, ...)"
  echo "  - Bytespider (Bytedance/TikTok) — history of abusive high-volume crawling"
  echo "  - Requests with an empty User-Agent header (typical for scrapers)"
  echo ""
  echo "Never blocked (allowlist): Google/Bing search, uptime monitoring (HetrixTools),"
  echo "E2E test runners (Playwright)."
  echo ""
  echo "The difference between the modes is AI crawlers only:"
  echo "  1) Staging – additionally blocks ALL AI crawlers and assistants"
  echo "     (GPTBot, ClaudeBot, PerplexityBot, Google-Extended, CCBot, meta, Apple)."
  echo "     For preview/staging systems that must not end up in any AI index."
  echo "  2) Production – allows major AI assistants (ChatGPT, Claude, Perplexity,"
  echo "     Gemini) so the site remains discoverable via AI search."
  echo ""
  echo "The list can be edited later in /etc/nginx/snippets/bot-filter.nginx,"
  echo "individual AI crawlers can also be controlled per-site via robots.txt."
  read -rp 'Option [2]: ' botFilterOption
  case "${botFilterOption}" in
  1)
    botFilterMode='staging'
    echo "Bot filter: staging (all AI crawlers blocked)"
    ;;
  *)
    botFilterMode='production'
    echo "Bot filter: production (abusive bots blocked, AI assistants allowed)"
    ;;
  esac
  echo ""

  # HTTP Basic Authentication (optional, recommended until go-live)
  echo "---------------------------------------"
  echo "Enable HTTP Basic Authentication?"
  echo "  Protects the site with a username/password until it goes live."
  echo "  Trusted private networks (10.x, 172.16.x, 192.168.x) bypass the password."
  read -rp "Enable BasicAuth? [y/N]: " basicAuthOption
  if [[ "${basicAuthOption}" =~ ^([yY][eE][sS]|[yY])$ ]]; then
    enableBasicAuth='true'
    read -rp "BasicAuth username [admin]: " basicAuthUser
    if [[ -z "${basicAuthUser}" ]]; then
      basicAuthUser='admin'
    fi
    basicAuthPassword=$(generatePassword)
    echo "BasicAuth enabled — Username: ${basicAuthUser}"
  else
    enableBasicAuth='false'
    basicAuthUser=''
    basicAuthPassword=''
    echo "BasicAuth disabled."
  fi
  echo ""

  # TYPO3 frontend login paths for nginx rate limiting and fail2ban
  echo "---------------------------------------"
  echo "TYPO3 frontend login protection (nginx rate limiting + fail2ban)."
  echo "Only relevant if the site will have a frontend login (member area,"
  echo "customer portal). Both protections can be added later at any time:"
  echo "  nginx:    /etc/nginx/snippets/rate-limiting-login.nginx  (+ nginx reload)"
  echo "  fail2ban: /etc/fail2ban/jail.local [typo3-fe-login]      (+ fail2ban reload)"
  read -rp "Will this site have a frontend login? [y/N]: " loginOption
  if [[ "${loginOption}" =~ ^([yY][eE][sS]|[yY])$ ]]; then
    hasFrontendLogin='true'
    echo "Enter the URL paths of all login pages — one per site language —"
    echo "separated by spaces or commas, e.g. /anmeldung/, /en/login/, /fr/connexion/"
    echo "Each path matches as a prefix: /en/login/ also covers /en/login/reset/."
    local loginPath invalidLoginPaths
    while true; do
      read -rp "Login paths [/anmeldung/ /en/login/]: " input
      typo3LoginPaths=$(normalizeList "${input}")
      # Also covers input that consists of separators only
      typo3LoginPaths=${typo3LoginPaths:-/anmeldung/ /en/login/}
      invalidLoginPaths=''
      for loginPath in ${typo3LoginPaths}; do
        isValidLoginPath "${loginPath}" || invalidLoginPaths="${invalidLoginPaths} ${loginPath}"
      done
      if [[ -z "${invalidLoginPaths}" ]]; then
        break
      fi
      warn "Invalid login path(s):${invalidLoginPaths}"
      warn "  A path starts with / (not / alone) and contains only letters, digits and . _ ~ / -"
    done

    echo "Login paths: ${typo3LoginPaths}"
  else
    hasFrontendLogin='false'
    typo3LoginPaths=''
    echo "No frontend login — login rate limiting and typo3-fe-login jail are skipped."
  fi
  echo ""

  # Node.js version for frontend builds (installed via nvm for www-data)
  echo "---------------------------------------"
  echo "Select the Node.js version for frontend builds (installed via nvm):"
  echo "  1) Node.js 24 (Active LTS, default)"
  echo "  2) Node.js 22 (maintenance mode from October 2026 — for legacy builds)"
  read -rp 'Option [1]: ' nodeOption
  case "${nodeOption}" in
  2)
    nodeVersion='22'
    ;;
  *)
    nodeVersion='24'
    ;;
  esac
  echo "Node.js version: ${nodeVersion}"
  echo ""

  # fail2ban: additional IP addresses / ranges to whitelist
  echo "---------------------------------------"
  echo "fail2ban ignoreip — addresses that are NEVER banned (lockout protection)."
  echo "Only add STATIC addresses: a company office with a fixed IP, or a VPN"
  echo "server (e.g. WireGuard) that admins connect through."
  echo "Do NOT add dynamic home/mobile IPs — once the provider reassigns them,"
  echo "a stale entry whitelists a stranger. If you have neither, leave empty;"
  echo "add later in /etc/fail2ban/jail.local (ignoreip) + 'systemctl reload fail2ban'."
  echo "Format: a single address (203.0.113.10 or 203.0.113.10/32, 2001:db8::10)"
  echo "or a network in CIDR notation (2001:db8:1:2::/64 — the whole /64)."
  local ignoreIpEntry ignoreIpStatus invalidIgnoreIps broadIgnoreIps broadOption
  while true; do
    read -rp "Static ignoreip entries (space- or comma-separated, Enter to skip): " input
    fail2banIgnoreIp=$(normalizeList "${input:-}")
    invalidIgnoreIps=''
    broadIgnoreIps=''
    for ignoreIpEntry in ${fail2banIgnoreIp}; do
      ignoreIpStatus=0
      validateIgnoreIpEntry "${ignoreIpEntry}" || ignoreIpStatus=$?
      if (( ignoreIpStatus == 1 )); then
        invalidIgnoreIps="${invalidIgnoreIps} ${ignoreIpEntry}"
      elif (( ignoreIpStatus == 2 )); then
        broadIgnoreIps="${broadIgnoreIps} ${ignoreIpEntry}"
      fi
    done
    if [[ -n "${invalidIgnoreIps}" ]]; then
      warn "Not an IPv4/IPv6 address or CIDR range:${invalidIgnoreIps}"
      continue
    fi
    if [[ -n "${broadIgnoreIps}" ]]; then
      warn "Broad range(s), larger than IPv4 /24 or IPv6 /64:${broadIgnoreIps}"
      warn "  Every address in such a range is never banned."
      read -rp "Use these entries anyway? [y/N]: " broadOption
      [[ "${broadOption}" =~ ^([yY][eE][sS]|[yY])$ ]] || continue
    fi
    break
  done
  if [[ -n "${fail2banIgnoreIp}" ]]; then
    echo "fail2ban ignoreip: 127.0.0.1/8 ::1 ${fail2banIgnoreIp}"
  fi
  echo ""

  # Export variables for use in other modules
  export wwwRoot composerDirectory typo3PublicDirectory
  export typo3CliName pathSettings pathAdditionalSettings systemPass
  export serverDomain backendPath adminEmail adminRealName botFilterMode
  export enableBasicAuth basicAuthUser basicAuthPassword
  export hasFrontendLogin typo3LoginPaths fail2banIgnoreIp
  export nodeVersion
}