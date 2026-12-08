#!/bin/sh
# Copyright logship LLC 2024
# Simple web-fetch logship installer script.
set -eu

CMD="${0##*/}"
# Piped through "curl ... | sh" there is no script file name, set a default
case "$CMD" in *.sh) ;; *) CMD='install.sh' ;; esac

bold=""
underline=""
standout=""
normal=""
black=""
red=""
green=""
yellow=""
blue=""
magenta=""
cyan=""
white=""
if test -t 1 && [ "${NO_COLOR:-}" != "1" ]; then
  ncolors=$(tput colors 2>/dev/null) || ncolors=0
  if test -n "$ncolors" && test "$ncolors" -ge 8; then
    bold="$(tput bold)"
    underline="$(tput smul)"
    standout="$(tput smso)"
    normal="$(tput sgr0)"
    black="$(tput setaf 0)"
    red="$(tput setaf 1)"
    green="$(tput setaf 2)"
    yellow="$(tput setaf 3)"
    blue="$(tput setaf 4)"
    magenta="$(tput setaf 5)"
    cyan="$(tput setaf 6)"
    white="$(tput setaf 7)"
  fi
fi

usage() {
  cat <<EOF
${bold}Usage:${normal} ${blue}${CMD}${normal} ${cyan}[OPTIONS]${normal}
  e.g. ${CMD} -adf ${green}# logship installer${normal}

  Providing no download/install arguments will install the database, frontend, and agent.
  Run in a terminal to configure interactively, or pass ${cyan}-y${normal} (with options) for an unattended install.

${bold}Options:${normal}
  ${cyan}-a${normal}, ${cyan}--agent${normal}
          Download and configure the logship agent
  ${cyan}-d${normal}, ${cyan}--database${normal}
          Download and configure the logship database
  ${cyan}-f${normal}, ${cyan}--frontend${normal}
          Download and configure the logship frontend
  ${cyan}-c${normal}, ${cyan}--cli${normal}
          Download and install logsh, the logship command line client

      ${cyan}--hostname${normal}
          [default: localhost] Set the backend hostname. Accepts a full URL;
          an ${cyan}https://${normal} host is used as-is (TLS on 443).
      ${cyan}--account${normal}
          [default: 00000000-0000-0000-0000-000000000001] Account GUID the agent ships to
      ${cyan}--registration-token${normal}
          Agent registration token used to authenticate to the backend.
          Also read from \$LOGSHIP_REGISTRATION_TOKEN, to keep it out of your shell history.
      ${cyan}--database-port${normal}
          [default: 5000] Set the database's listen port
      ${cyan}--frontend-port${normal}
          [default: 8000] Set the frontend's listen port
      ${cyan}--no-install${normal}
          Disable installation (systemd, or PATH for logsh)
      ${cyan}--overwrite${normal}
          Overwrite existing configurations
      ${cyan}--path${normal}
          [default: /opt/logship] Set install directory
      ${cyan}--bin-dir${normal}
          [default: /usr/local/bin] Set the directory logsh is installed into
      ${cyan}--data-root${normal}
          [default: /logship] Set the logship data directory
      ${cyan}--preview${normal}
          Download pre-release versions.

      ${cyan}--no-color${normal}
          Disable colorful output
  ${cyan}-y${normal}, ${cyan}--yes${normal}, ${cyan}--non-interactive${normal}
          Skip interactive prompts and install unattended
  ${cyan}-v${normal}, ${cyan}--verbose${normal}
          Enable verbose output
  ${cyan}-h${normal}, ${cyan}--help${normal}
          Print this help message

EOF
}

info() {
  printf "${bold}${blue}%s:${normal} %s\n" "$CMD" "$1"
}

verbose() {
  if [ "$opt_verbose" = 'true' ]; then
    printf "${bold}${yellow}%s:${normal} %s\n" "$CMD" "$1"
  fi
}

err() {
  printf "${bold}${red}%s:${normal}${red} %s${normal}\n" "$CMD" "$1" >&2
  exit 1
}

# Detect architecture. The same CPU is spelled differently across kernels:
# Apple Silicon reports arm64 where Linux reports aarch64, and the BSDs report
# amd64 where Linux reports x86_64.
case "$(uname -m)" in
x86_64 | amd64) architecture="x64" ;;
aarch64 | arm64) architecture="arm64" ;;
*) err "Unsupported architecture: $(uname -m)" ;;
esac

# Detect operating system
case "$(uname -s)" in
Darwin) operating_system="osx" ;;
Linux) operating_system="linux" ;;
*) err "Unsupported operating system: $(uname -s)" ;;
esac

verbose_ship() {
  # Was this a waste of time? Maybe
  if [ "$opt_verbose" = 'true' ]; then
    printf "         %s*%s    _______                                                     \n" "$bold$white" "$normal"
    printf "           %s*%s  |   %s==%s|                                            %s_%s        \n" "$bold$white" "$normal" "$bold" "$normal" "$bold" "$normal"
    printf "           ||_|     |%s[||]%s[||]%s[||]%s[||]%s[||]%s[||]%s[||]%s[||]%s[||]%s[||]%s[||]%s|%s        \n" "$blue" "$green" "$blue" "$red" "$white" "$green" "$white" "$red" "$white" "$blue" "$magenta" "$normal$bold" "$normal"
    printf "          _||_|     |%s[||]%s[||]%s[||]%s[||]%s[||]%s[||]%s[||]%s[||]%s[||]%s[||]%s[||]%s|%s___     \n" "$red" "$white" "$blue" "$magenta" "$white" "$green" "$green" "$white" "$white" "$red" "$blue" "$normal$bold" "$normal"
    printf "         |......................................................o.../     \n"
    printf "         \\\\........................................................./      \n"
    printf "%s_,_,~_,~')_,~')_,~')_,~')_,~')_,~')_~')_,~')_~')_,~')_,~')_,~')_,~')_,~')%s\n\n" "$bold$blue" "$normal"
  fi
}

invalid_arg() {
  printf >&2 "${bold}${red}%s:${normal}  %s: '${yellow}%s${normal}'\n" "$CMD" "$1" "$2"
  usage
  exit 2
}
check() { { [ "$1" != "$EOL" ] && [ "$1" != '--' ]; } || invalid_arg "missing argument" "$2"; } # avoid infinite loop

is_valid_port() {
  printf '%s' "$1" | grep -Eq '^[0-9]+$' && [ "$1" -ge 0 ] && [ "$1" -le 65535 ]
}

check_port() {
  is_valid_port "$1" || err "Argument value \"$1\" is not a valid port."
}

# Interactive prompts read from /dev/tty so they work under "curl ... | sh",
# where stdin is the script itself rather than the terminal.
is_interactive() {
  [ "$opt_yes" != 'true' ] && [ -t 1 ] && [ -r /dev/tty ]
}

ask() {
  # ask "prompt" "default" -> echoes the answer.
  # Pre-fills the default as editable text where the shell supports it (bash),
  # otherwise shows it as a [hint]. Empty input always falls back to the default.
  if [ -n "${BASH_VERSION:-}" ]; then
    printf "${bold}${blue}%s${normal}: " "$1" >/dev/tty
    # shellcheck disable=SC3045 # read -e/-i is guarded behind the bash check above
    read -r -e -i "$2" _answer </dev/tty
  else
    printf "${bold}${blue}%s${normal} [${cyan}%s${normal}]: " "$1" "$2" >/dev/tty
    read -r _answer </dev/tty
  fi
  [ -z "$_answer" ] && _answer="$2"
  printf '%s' "$_answer"
}

ask_yn() {
  # ask_yn "prompt" "Y|N" -> returns 0 for yes, 1 for no
  case "$2" in [Yy]*) _hint='Y/n' ;; *) _hint='y/N' ;; esac
  printf "${bold}${blue}%s${normal} [${cyan}%s${normal}]: " "$1" "$_hint" >/dev/tty
  read -r _answer </dev/tty
  [ -z "$_answer" ] && _answer="$2"
  case "$_answer" in [Yy]*) return 0 ;; *) return 1 ;; esac
}

ask_secret() {
  # ask_secret "prompt" "default" -> reads a secret without echoing it.
  printf "${bold}${blue}%s${normal}: " "$1" >/dev/tty

  # Turn off terminal echo around the read so the value never renders.
  _stty_saved=$(stty -g </dev/tty 2>/dev/null) || _stty_saved=''
  [ -n "$_stty_saved" ] && stty -echo </dev/tty 2>/dev/null
  read -r _answer </dev/tty
  [ -n "$_stty_saved" ] && stty "$_stty_saved" </dev/tty 2>/dev/null

  printf '\n' >/dev/tty 
  [ -z "$_answer" ] && _answer="$2"
  printf '%s' "$_answer"
}

was_set() {
  # was_set <option-name> -> true if that option was passed on the command line.
  case " $explicit_opts " in
  *" $1 "*) return 0 ;;
  *) return 1 ;;
  esac
}

ask_port() {
  # ask_port "prompt" "default" -> echoes a valid port, re-prompting on error
  while true; do
    _port="$(ask "$1" "$2")"
    if is_valid_port "$_port"; then
      printf '%s' "$_port"
      return 0
    fi
    printf "${bold}${red}Invalid port: '%s'. Enter a number between 0 and 65535.${normal}\n" "$_port" >/dev/tty
  done
}

backend_url() {
  # backend_url "hostname" "port" -> full URL the agent/frontend use to reach
  # the backend. Honors an http(s):// scheme in the hostname: an https host
  # (or one with an explicit :port) is used as-is; a bare/http host gets the
  # configured port appended. So "https://backend.logship.io" stays TLS on 443,
  # while "localhost" becomes "http://localhost:$port".
  _scheme='http'
  _h="$1"
  case "$_h" in
  https://*) _scheme='https' && _h="${_h#https://}" ;;
  http://*) _h="${_h#http://}" ;;
  esac
  _h="${_h%%/*}" # strip any path
  case "$_h" in
  *:*) printf '%s://%s' "$_scheme" "$_h" ;; # host already has :port
  *) if [ "$_scheme" = 'https' ]; then
    printf 'https://%s' "$_h" # https: assume 443
  else
    printf 'http://%s:%s' "$_h" "$2" # http/bare: append port
  fi ;;
  esac
}

is_local_url() {
  # is_local_url "url" -> true when the URL points at this machine (loopback).
  case "$1" in
  *://localhost | *://localhost:* | *://127.0.0.1 | *://127.0.0.1:* | *://\[::1\] | *://\[::1\]:*) return 0 ;;
  *) return 1 ;;
  esac
}

is_valid_guid() {
  printf '%s' "$1" | grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' &&
    [ "$1" != '00000000-0000-0000-0000-000000000000' ]
}

check_guid() {
  is_valid_guid "$1" || err "Argument value \"$1\" is not a valid account GUID (expected 8-4-4-4-12 hex, not all zeros)."
}

ask_guid() {
  # ask_guid "prompt" "default" -> echoes a valid GUID, re-prompting on error
  while true; do
    _guid="$(ask "$1" "$2")"
    if is_valid_guid "$_guid"; then
      printf '%s' "$_guid"
      return 0
    fi
    printf "${bold}${red}Invalid GUID: '%s'. Expected 8-4-4-4-12 hex, not all zeros.${normal}\n" "$_guid" >/dev/tty
  done
}

opt_hostname='localhost'
opt_account='00000000-0000-0000-0000-000000000001'
opt_registration_token="${LOGSHIP_REGISTRATION_TOKEN:-}"
opt_data_root='/logship'
opt_path='/opt/logship'
opt_bin_dir='/usr/local/bin'
opt_database_port='5000'
# LC_ALL=C because BSD/macOS tr rejects the raw bytes from urandom as invalid
# multibyte input ("Illegal byte sequence") under a UTF-8 locale.
opt_database_password="$(head /dev/urandom | LC_ALL=C tr -dc 'a-zA-Z0-9' | head -c 24)"
opt_frontend_port='8000'
opt_tag="latest"
opt_agent=''
opt_database=''
opt_frontend=''
opt_logsh=''
opt_noinstall=''
opt_verbose=''
opt_help=''
opt_overwrite=''
opt_yes=''

database_config_updated='false'
database_password_updated='false'

# Track which options were passed explicitly so interactive mode doesn't re-prompt
# for them (and never echoes an arg'd secret). Space-delimited option names.
explicit_opts=''

# parse command-line options
set -- "$@" "${EOL:=$(printf '\1\3\3\7')}" # end-of-list marker
while [ "$1" != "$EOL" ]; do
  opt="$1"
  shift
  # shellcheck disable=SC2295,SC2034
  case "$opt" in
  # Services
  -a | --agent) opt_agent=true ;;
  -d | --database) opt_database=true ;;
  -f | --frontend) opt_frontend=true ;;
  -c | --cli) opt_logsh=true ;;

  # Install options
  -p | --path)
    check "$1" "$opt"
    opt_path="${1%%/}"
    explicit_opts="$explicit_opts path"
    shift
    ;;
  --bin-dir)
    check "$1" "$opt"
    opt_bin_dir="${1%%/}"
    explicit_opts="$explicit_opts bin-dir"
    shift
    ;;
  --hostname)
    check "$1" "$opt"
    opt_hostname="${1%%/}"
    explicit_opts="$explicit_opts hostname"
    shift
    ;;
  --account)
    check "$1" "$opt"
    check_guid "$1"
    opt_account="$1"
    explicit_opts="$explicit_opts account"
    shift
    ;;
  --registration-token)
    check "$1" "$opt"
    opt_registration_token="$1"
    explicit_opts="$explicit_opts registration-token"
    shift
    ;;
  --overwrite) opt_overwrite=true ;;
  --data-root)
    check "$1" "$opt"
    opt_data_root="${1%%/}"
    explicit_opts="$explicit_opts data-root"
    shift
    ;;
  --database-port)
    check "$1" "$opt"
    check_port "$1"
    opt_database_port="$1"
    explicit_opts="$explicit_opts database-port"
    shift
    ;;
  --frontend-port)
    check "$1" "$opt"
    check_port "$1"
    opt_frontend_port="$1"
    explicit_opts="$explicit_opts frontend-port"
    shift
    ;;
  --preview)
    opt_tag='latest'
    ;;
  --no-install) opt_noinstall=true ;;

    # Installer Script Options
  --no-color)
    bold=""
    underline=""
    standout=""
    normal=""
    black=""
    red=""
    green=""
    yellow=""
    blue=""
    magenta=""
    cyan=""
    white=""
    ;;
  -y | --yes | --non-interactive) opt_yes=true ;;
  -v | --verbose) opt_verbose=true ;;
  -h | --help) opt_help=true ;;

  # process special cases
  --) while [ "$1" != "$EOL" ]; do
    set -- "$@" "$1"
    shift
  done ;;                                                                # parse remaining as positional
  --[!=]*=*) set -- "${opt%%=*}" "${opt#*=}" "$@" ;;                     # "--opt=arg"  ->  "--opt" "arg"
  -[A-Za-z0-9] | -*[!A-Za-z0-9]*) invalid_arg "invalid option" "$opt" ;; # anything invalid like '-*'
  -?*)
    other="${opt#-?}"
    set -- "${opt%$other}" "-${other}" "$@"
    ;;                     # "-abc"  ->  "-a" "-bc"
  *) set -- "$@" "$opt" ;; # positional, rotate to the end
  esac
done
shift

if [ "$opt_help" = "true" ]; then
  printf "%slogship installer%s\n\n" "$bold" "$normal"
  verbose_ship
  usage
  exit 0
fi

# Remember whether the user explicitly picked components before we prompt/default.
components_explicit=false
if [ -n "$opt_agent" ] || [ -n "$opt_database" ] || [ -n "$opt_frontend" ] || [ -n "$opt_logsh" ]; then
  components_explicit=true
fi

interactive_config() {
  info "Interactive setup. Press enter to accept each [default]. Re-run with ${cyan}-y${normal} for an unattended install."

  if [ "$components_explicit" != 'true' ]; then
    if ask_yn 'Install the logship database?' Y; then opt_database=true; fi
    if ask_yn 'Install the logship frontend?' Y; then opt_frontend=true; fi
    if ask_yn 'Install the logship agent?' Y; then opt_agent=true; fi
    if ask_yn 'Install logsh, the logship CLI?' N; then opt_logsh=true; fi
  fi

  was_set hostname || opt_hostname="$(ask 'Hostname' "$opt_hostname")"
  if ! was_set path; then
    opt_path="$(ask 'Install directory' "$opt_path")"
    opt_path="${opt_path%%/}"
  fi

  # The agent and frontend need the database port too: it is how they address
  # the backend, whether or not that backend is being installed here.
  if [ "$opt_database" = 'true' ] || [ "$opt_frontend" = 'true' ] || [ "$opt_agent" = 'true' ]; then
    was_set database-port || opt_database_port="$(ask_port 'Database listen port' "$opt_database_port")"
  fi

  if [ "$opt_database" = 'true' ] && ! was_set data-root; then
    opt_data_root="$(ask 'Data directory' "$opt_data_root")"
    opt_data_root="${opt_data_root%%/}"
  fi

  if [ "$opt_frontend" = 'true' ]; then
    was_set frontend-port || opt_frontend_port="$(ask_port 'Frontend listen port' "$opt_frontend_port")"
  fi

  if [ "$opt_agent" = 'true' ]; then
    was_set account || opt_account="$(ask_guid 'Account GUID the agent ships to' "$opt_account")"
    was_set registration-token || opt_registration_token="$(ask_secret 'Agent registration token (blank for none)' "$opt_registration_token")"
  fi

  if [ "$opt_logsh" = 'true' ] && ! was_set bin-dir; then
    opt_bin_dir="$(ask 'logsh install directory' "$opt_bin_dir")"
    opt_bin_dir="${opt_bin_dir%%/}"
  fi
}

was_interactive=false
if is_interactive; then
  was_interactive=true
  interactive_config
fi

# Default install to true if none are specified (unattended run, no components
# chosen). logsh is opt-in: it is a client, not part of the server install.
if [ "$was_interactive" != 'true' ] && [ "$components_explicit" != 'true' ]; then
  opt_agent=true
  opt_database=true
  opt_frontend=true
fi

if [ "$opt_agent" != 'true' ] && [ "$opt_database" != 'true' ] &&
  [ "$opt_frontend" != 'true' ] && [ "$opt_logsh" != 'true' ]; then
  err "No components selected to install. Choose the agent, database, frontend, and/or logsh."
fi

# Sanitize the identifier values written into the JSON config. Hostnames, GUIDs,
# and registration tokens (JWTs) never contain whitespace, so strip any that slipped
# in — e.g. a trailing newline from `RTOKEN=$(cat token)` or a wrapped paste — which
# would otherwise land as a raw newline inside a JSON string and break the config.
# (Paths are left alone: they may legitimately contain spaces.)
opt_hostname=$(printf '%s' "$opt_hostname" | tr -d '[:space:]')
opt_account=$(printf '%s' "$opt_account" | tr -d '[:space:]')
opt_registration_token=$(printf '%s' "$opt_registration_token" | tr -d '[:space:]')

# Derive the scheme-aware URLs. Accepts a pasted URL from both interactive and
# --hostname input. These are also what we print, so the links users click match
# what the services are actually configured with.
opt_backend_url="$(backend_url "$opt_hostname" "$opt_database_port")"
opt_site_root="$(backend_url "$opt_hostname" "$opt_frontend_port")"

# True when any component needs a systemd unit. logsh is just a binary on PATH.
installs_a_service=false
if [ "$opt_agent" = 'true' ] || [ "$opt_database" = 'true' ] || [ "$opt_frontend" = 'true' ]; then
  installs_a_service=true
fi

ensure() {
  if ! "$@"; then err "command failed: $*"; fi
}

need_cmd() {
  if ! check_cmd "$1"; then
    err "need '$1' (command not found)"
  fi
}

need_cmds() {
  missing_cmds=""
  for cmd in "$@"; do
    if ! check_cmd "$cmd"; then
      if [ -z "$missing_cmds" ]; then
        missing_cmds="$cmd"
      else
        missing_cmds="$missing_cmds $cmd"
      fi
    fi
  done

  if [ -n "$missing_cmds" ]; then
    err "Install required command(s) to continue. $bold$missing_cmds$normal"
  fi
}

check_cmd() {
  command -v "$1" >/dev/null 2>&1
}

# Set by need_downloader(). Neither tool is universal — macOS ships curl and no
# wget, minimal Linux images frequently the reverse — so use whichever is there.
downloader=''
wget_has_tls_opts='false'

need_downloader() {
  if check_cmd curl; then
    downloader='curl'
  elif check_cmd wget; then
    downloader='wget'
    if wget --help 2>&1 | grep -q -- '--https-only'; then
      wget_has_tls_opts='true'
    else
      info "${bold}${yellow}Warning:${normal} the installed wget version can't pin TLS; downloads are not guaranteed secure."
    fi
  else
    err "Install ${bold}curl${normal} or ${bold}wget${normal} to continue."
  fi
  verbose "Downloading with $downloader."
}

fetch() {
  # fetch <url> <destination-file>
  # https is pinned across the whole exchange, redirects included: the release
  # hosts redirect, and without this a redirect could quietly downgrade the
  # download to plain http. Both tools fail on an HTTP error rather than writing
  # the error page out as if it were the payload.
  if [ "$downloader" = 'curl' ]; then
    ensure curl --proto '=https' --tlsv1.2 --retry 3 --fail --location \
      --progress-bar --output "$2" "$1"
  elif [ "$wget_has_tls_opts" = 'true' ]; then
    ensure wget -q --https-only --secure-protocol=TLSv1_2 -O "$2" "$1"
  else
    ensure wget -q -O "$2" "$1"
  fi
}

run_or_sudo() {
  if [ "$(id -u)" -eq 0 ]; then
    ensure "$@"
    verbose "Executed \`$*\`."
  elif check_cmd sudo; then
    info "Elevated permission required to execute \`$*\`."
    ensure sudo "$@"
    info "${cyan}[sudo]${normal} Executed \`$*\`."
  elif "$@" 2>/dev/null; then
    verbose "Executed \`$*\`."
  else
    err "Command failed and sudo is unavailable: \`$*\`"
  fi
}

systemd_install() {
  verbose "Creating unit file for $1"
  tempfile="$(mktemp "${TMPDIR:-/tmp}/$1-XXXXXXXXXXXXXXXX")"
  cat <<EOF >"$tempfile"
[Unit]
Description=$1
Documentation=https://docs.logship.io/

[Service]
ExecStart=$2/$3
WorkingDirectory=$2
Restart=on-failure
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF
  run_or_sudo mv -f "$tempfile" "/lib/systemd/system/$1.service"
  run_or_sudo systemctl daemon-reload
}

systemd_setup() {
  _service="$1"
  if systemctl list-unit-files | grep -q "^$_service.service"; then
    verbose "The $_service service already exists"
    if systemctl is-active --quiet "$_service"; then
      run_or_sudo systemctl stop "$_service"
      verbose "Stopped the $_service service."
    else
      verbose "The $_service service is not running."
    fi
  else
    verbose "The $_service service does not exist."
    systemd_install "$_service" "$2" "$3"
  fi

  run_or_sudo systemctl enable "$_service.service"
}

download_ar_release() {
  # download_ar_release <service> <dest-dir> <exe> -> fetch the build of a
  # logship service matching this host from the artifact host and unpack it into
  # <dest-dir>. The shipped appsettings are dropped first so an existing local
  # configuration is never clobbered by the release's defaults.
  _service="$1"
  _dest="$2"
  _exe="$3"
  _url="https://ar.logship.io/release/${_service}/${operating_system}-${architecture}/${opt_tag}"
  _tempdir="$(mktemp -d "${TMPDIR:-/tmp}/installer-$_service-XXXXXXXXXXXXXXXX")"

  verbose "Using temporary directory $_tempdir"
  info "Downloading $_service..."
  verbose "Download URL: $_url"
  fetch "$_url" "$_tempdir/release.zip"
  verbose "Downloaded $_service."

  verbose "Extracting files..."
  ensure unzip -qq "$_tempdir/release.zip" -d "$_tempdir/extract"
  rm -f "$_tempdir/extract/appsettings.json" "$_tempdir/extract/appsettings.Development.json"

  run_or_sudo mkdir -p "$_dest"
  run_or_sudo cp -rf "$_tempdir/extract/." "$_dest"
  run_or_sudo chmod +x "$_dest/$_exe"

  verbose "Cleaning up $_tempdir"
  rm -rf "$_tempdir"
}

config_written='false'

install_config() {
  # install_config <target> <writer-function> -> write the configuration unless
  # one is already there; --overwrite replaces it. Sets config_written so the
  # caller can report on a fresh config (returning non-zero would trip set -e).
  config_written='false'
  if [ ! -e "$1" ]; then
    "$2" "$1"
    config_written='true'
    return 0
  fi

  if [ "$opt_overwrite" = 'true' ]; then
    info "--overwrite: Overwriting existing configuration \"$1\"."
    "$2" "$1"
    config_written='true'
    return 0
  fi

  verbose "Configuration \"$1\" already exists. Use --overwrite to overwrite existing configuration."
}

write_agent_config() {
  verbose "Writing agent configuration to $1"
  tempfile="$(mktemp "${TMPDIR:-/tmp}/agent-config-XXXXXXXXXXXXXXXX")"
  cat <<EOF >"$tempfile"
{
  "Kestrel": {
    "Endpoints": {
      "Default": {
        "Url": "http://*:57421"
      }
    }
  },
  "Output": {
    "endpoint": "$opt_backend_url",
    "account": "$opt_account",
    "interval": "00:00:01",
    "maximumBufferSize": 40000,
    "maximumFlushSize": 5000,
    "health": {
      "interval": "00:00:05"
    },
    "registration": {
      "registrationToken": "$opt_registration_token"
    }
  },
  "Logging": {
    "LogLevel": {
      "Default": "Information",
      "System.Net.Http.HttpClient.Default": "Warning"
    }
  },
  "Sources": {
    "DiskInformation": {
      "enabled": true,
      "interval": "00:00:05"
    },
    "HealthChecks": {
      "enabled": true,
      "targets": [
        {
          "endpoint": "$opt_backend_url",
          "interval": "00:01:00",
          "includeResponseHeaders": true,
          "includeResponseBody": true
        }
      ]
    },
    "JournalCtl": {
      "enabled": true,
      "flags": 0,
      "includeFields": ["USERID"],
      "filters": [
        {
          "matchAny": [
            {
              "hasField": "CONTAINER_NAME"
            },
            {
              "fieldEquals": {
                "field": "SYSLOG_IDENTIFIER",
                "value": "Logship.Agent.ConsoleHost"
              }
            },
            {
              "fieldEquals": {
                "field": "SYSLOG_IDENTIFIER",
                "value": "sshd"
              }
            }
          ]
        }
      ]
    },
    "NetworkInformation": {
      "enabled": true,
      "interval": "00:00:15"
    },
    "Proc": {
      "enabled": true,
      "interval": "00:00:05"
    },
    "Proc.OpenFiles": {
      "enabled": true,
      "interval": "00:05:00"
    },
    "Proc.Modules": {
      "enabled": true,
      "interval": "00:00:10"
    },
    "ProcessInformation": {
      "enabled": true,
      "interval": "00:00:30"
    },
    "SystemInformation": {
      "enabled": true,
      "interval": "01:00:00"
    },
    "UDPListener": {
      "enabled": true,
      "port": 49999
    },
    "Internals": {
      "enabled": true,
      "interval": "00:00:15",
      "enableMetrics": true,
      "enableTracing": true
    }
  }
}
EOF
  run_or_sudo mv -f "$tempfile" "$1"
}

install_agent() {
  agent_path="$opt_path/agent"
  service_name="logship-agent"
  exe="Logship.Agent.ConsoleHost"
  file="LogshipAgent-$operating_system-$architecture.zip"
  tempdir="$(mktemp -d "${TMPDIR:-/tmp}/installer-$service_name-XXXXXXXXXXXXXXXX")"

  verbose "Using temporary directory $tempdir"
  info "Downloading $service_name..."
  fetch "https://github.com/logship-io/logship-agent/releases/latest/download/$file" "$tempdir/$file"
  verbose "Downloaded $service_name."

  verbose "Extracting files..."
  ensure unzip -qq "$tempdir/$file" -d "$tempdir/extract"
  run_or_sudo mkdir -p "$agent_path"
  run_or_sudo cp -f "$tempdir/extract/$exe" "$agent_path/$exe"
  run_or_sudo chmod +x "$agent_path/$exe"

  verbose "Cleaning up $tempdir"
  rm -rf "$tempdir"

  install_config "$agent_path/appsettings.json" write_agent_config

  if [ -z "$opt_noinstall" ]; then
    systemd_setup "$service_name" "$agent_path" "$exe"
    # Don't auto-start the agent: let the user review/edit the config first.
    # The final install message tells them how to start it.
  else
    verbose "Skipping installation of $service_name"
  fi

  info "Configuration of $service_name complete."
}

write_database_config() {
  verbose "Writing database configuration to $1"
  tempfile="$(mktemp "${TMPDIR:-/tmp}/database-XXXXXXXXXXXXXXXX")"
  cat <<EOF >"$tempfile"
{
  "DataRoot": "$opt_data_root",
  "SiteRoot": "$opt_site_root",
  "ListenPort": $opt_database_port,
  "agent": {
    "udpMetricsEndpoint": "127.0.0.1:49999"
  },
  "database": {
    "enable": true,
    "master": {
      "enable": true
    },
    "endpoints": {
      "worker": [
        "net.tcp://0.0.0.0:6000"
      ],
      "master": [
        "net.tcp://127.0.0.1:6000"
      ]
    },
    "services": {
      "keyvalue": {
        "enable": true,
        "dataPath": "$opt_data_root/kvs"
      },
      "transactionManager": {
        "enable": true
      },
      "transactionLog": {
        "enable": true,
        "disk": {
          "enable": true,
          "path": "$opt_data_root/tlog"
        },
        "memory": {
          "enable": false
        }
      },
      "gateway": {
        "enable": true
      },
      "partitionManager": {
        "enable": true
      }
    }
  },
  "backend": {
    "enable": true,
    "endpoints": {
      "worker": [
        "net.tcp://0.0.0.0:6002"
      ],
      "master": [
        "net.tcp://127.0.0.1:6002"
      ]
    },
    "database": {
      "worker": [
        "net.tcp://127.0.0.1:6000"
      ],
      "master": [
        "net.tcp://127.0.0.1:6000"
      ]
    },
    "services": {
      "configService": {
        "enable": true
      },
      "inflowService": {
        "enable": true
      },
      "collectorService": {
        "enable": true,
        "tempPath": "$opt_data_root/tmp/"
      },
      "searchExecutorService": {
        "enable": true,
        "dataPath": "$opt_data_root/searchdata/",
        "minimumFreeSpaceBytes": 5368709120,
        "minimumFreeSpacePercentage": 15.0
      },
      "searchQueryService": {
        "enable": true
      },
      "accountsService": {
        "enable": true,
        "jwt": {
          "enable": true,
          "issuer": "logship",
          "audience": "logship"
        }
      },
      "messengerService": {
        "enable": true
      },
      "dashboardService": {
        "enable": true
      },
      "evaluatorManagerService": {
        "enable": true
      },
      "evaluatorRunnerService": {
        "enable": true
      },
      "blobStorageService": {
        "enable": true,
        "dataPath": "blobs",
        "maximumExtentBytes": 1048576,
        "maximumSegmentBytes": 8388608,
        "maximumAccountBytes": 1073741824,
        "maximumObjects": 10000,
        "maximumSessions": 100,
        "maximumQueuedOperations": 16,
        "maximumReaders": 8,
        "maximumMetadataBytes": 65536,
        "physicalReserveBytes": 134217728,
        "maintenanceReserveBytes": 67108864,
        "maximumOpenPartitions": 8,
        "maximumConcurrentTransfers": 2,
        "maximumQueuedRequests": 16,
        "maximumConcurrentMaintenance": 1,
        "maximumQueuedMaintenance": 4,
        "metadataCacheKiB": 4096,
        "metadataBusyTimeoutSeconds": 5,
        "maximumRecordBytes": 1048576,
        "maximumRecordReferences": 64,
        "maximumIndexedFileRows": 1024,
        "maximumPendingRecordBytes": 16777216,
        "maximumPendingRecords": 100,
        "maximumCleaningExtents": 128,
        "maximumRetirementEntries": 100,
        "maximumMaintenanceOperations": 64,
        "uploadInactivity": "00:15:00",
        "attachmentDeadline": "00:15:00",
        "maximumSegmentAge": "00:05:00",
        "preparationTimeout": "00:05:00",
        "maximumDownloadDuration": "00:05:00",
        "durabilityTimeout": "00:01:00",
        "maintenanceInterval": "00:00:05"
      },
      "setupService": {
        "enable": true,
        "provision": true,
        "accounts": [
          {
            "accountId": "$opt_account",
            "accountName": "Default Account"
          }
        ],
        "users": [
          {
            "userId": "00000000-0000-0000-0000-00000000cafe",
            "username": "admin",
            "password": "$opt_database_password",
            "firstname": "Logship",
            "lastname": "Admin",
            "email": "admin@example.com",
            "defaultGlobalPermissions": [
              "Logship.Global.Admin"
            ],
            "defaultAccounts": [
              {
                "accountId": "$opt_account",
                "userPermissions": [
                  "Logship.Account.Admin"
                ]
              }
            ]
          }
        ]
      }
    },
    "master": {
      "enable": true
    }
  }
}
EOF
  run_or_sudo mv -f "$tempfile" "$1"
}

install_database() {
  database_path="$opt_path/database"
  service_name="logship-database"
  exe="Logship.Host.ConsoleHost"

  run_or_sudo mkdir -p "$opt_data_root"
  download_ar_release "$service_name" "$database_path" "$exe"

  # The provisioned admin password only takes effect on a fresh data directory;
  # an existing one keeps whatever password it was set up with.
  if [ -e "$database_path/appsettings.json" ] && [ "$opt_overwrite" = 'true' ] &&
    [ -n "$(find "$opt_data_root" -mindepth 1 -maxdepth 1)" ]; then
    info "The data directory is not empty. Admin password won't be updated. Delete datafiles files in \"$opt_data_root\" to reset to the password in configuration."
  else
    database_password_updated='true'
  fi

  install_config "$database_path/appsettings.json" write_database_config
  database_config_updated="$config_written"

  if [ -z "$opt_noinstall" ]; then
    systemd_setup "$service_name" "$database_path" "$exe"
    run_or_sudo systemctl restart "$service_name.service"
  else
    verbose "Skipping installation of $service_name"
  fi

  info "Configuration of $service_name complete."
}

write_frontend_config() {
  verbose "Writing frontend configuration to $1"
  tempfile="$(mktemp "${TMPDIR:-/tmp}/frontend-XXXXXXXXXXXXXXXX")"
  cat <<EOF >"$tempfile"
{
  "AllowedHosts": "*",
  "Kestrel": {
    "Endpoints": {
      "Http": {
        "Url": "http://+:$opt_frontend_port"
      }
    }
  },
  "ClientSettings": {
    "BackendUrl": "$opt_backend_url",
    "MetricsInflowRootSchema": "logship.frontend.ui.",
    "MetricsInflowAccount": "$opt_account"
  }
}
EOF
  run_or_sudo mv -f "$tempfile" "$1"
}

install_frontend() {
  frontend_path="$opt_path/frontend"
  service_name="logship-frontend"
  exe="fe-react"

  download_ar_release "$service_name" "$frontend_path" "$exe"
  install_config "$frontend_path/appsettings.json" write_frontend_config

  if [ -z "$opt_noinstall" ]; then
    systemd_setup "$service_name" "$frontend_path" "$exe"
    run_or_sudo systemctl restart "$service_name.service"
  else
    verbose "Skipping installation of $service_name"
  fi

  info "Configuration of $service_name complete."
}

logsh_target() {
  # logsh releases are named by rust target triple rather than the
  # "<os>-<arch>" the .NET services use, so map onto that here.
  case "$architecture" in
  x64) _cpu='x86_64' ;;
  arm64) _cpu='aarch64' ;;
  *) err "Unsupported architecture for logsh: $architecture" ;;
  esac

  if [ "$operating_system" = 'osx' ]; then
    printf '%s-apple-darwin' "$_cpu"
  elif ldd --version 2>&1 | grep -qi musl; then
    printf '%s-unknown-linux-musl' "$_cpu"
  else
    printf '%s-unknown-linux-gnu' "$_cpu"
  fi
}

install_logsh() {
  target="$(logsh_target)"
  url="https://github.com/logship-io/logsh/releases/latest/download/logsh-$target"
  tempdir="$(mktemp -d "${TMPDIR:-/tmp}/installer-logsh-XXXXXXXXXXXXXXXX")"

  verbose "Using temporary directory $tempdir"
  info "Downloading logsh ($target)..."
  verbose "Download URL: $url"
  fetch "$url" "$tempdir/logsh"
  ensure chmod +x "$tempdir/logsh"

  if [ -n "$opt_noinstall" ]; then
    ensure mv -f "$tempdir/logsh" ./logsh
    rm -rf "$tempdir"
    info "Downloaded logsh to \"./logsh\"."
  else
    run_or_sudo mkdir -p "$opt_bin_dir"
    run_or_sudo mv -f "$tempdir/logsh" "$opt_bin_dir/logsh"
    rm -rf "$tempdir"
    info "Installed logsh to \"$opt_bin_dir/logsh\"."
  fi
}

write_uninstall() {
  verbose "Writing uninstall script to $opt_path/uninstall.sh"
  # logsh lives outside the install root, so it only gets removed when this run
  # was the thing that put it on PATH.
  logsh_removal=': # logsh was not installed by this run'
  if [ "$opt_logsh" = 'true' ] && [ -z "$opt_noinstall" ]; then
    logsh_removal="rm -f \"$opt_bin_dir/logsh\""
  fi

  tempfile="$(mktemp "${TMPDIR:-/tmp}/uninstall-XXXXXXXXXXXXXXXX")"
  cat <<EOF >"$tempfile"
#!/bin/sh
if [ "\$(id -u)" -ne 0 ]; then
  exec sudo "\$0" "\$@"
fi
printf '%s' "Uninstall logship? (y/n): This will delete everything under \"$opt_path\". "
read -r choice
case "\$choice" in
[Yy]|[Yy][Ee][Ss])
  systemctl disable logship-agent.service
  systemctl disable logship-database.service
  systemctl disable logship-frontend.service
  systemctl stop logship-agent.service
  systemctl stop logship-database.service
  systemctl stop logship-frontend.service
  rm -f /lib/systemd/system/logship-agent.service
  rm -f /lib/systemd/system/logship-database.service
  rm -f /lib/systemd/system/logship-frontend.service
  systemctl daemon-reload
  $logsh_removal
  rm -rf "$opt_path"
  echo "Done"
  exit 0
  ;;
[Nn]|[Nn][Oo])
  echo "Exiting"
  exit 0
  ;;
*)
  echo "Invalid choice, please enter 'y' or 'n'."
  exit 1
  ;;
esac
EOF
  run_or_sudo mkdir -p "$opt_path"
  run_or_sudo mv -f "$tempfile" "$opt_path/uninstall.sh"
  run_or_sudo chmod +x "$opt_path/uninstall.sh"
}

main() {
  need_cmds chmod cp grep head id mkdir mktemp mv rm tr uname
  need_downloader
  if [ "$installs_a_service" = 'true' ]; then
    need_cmd unzip
  fi
  if [ "$opt_database" = 'true' ]; then
    need_cmd find
  fi

  # Only the services need systemd; logsh is just a binary on PATH.
  if [ -z "$opt_noinstall" ] && [ "$installs_a_service" = 'true' ]; then
    if [ "$operating_system" != "linux" ]; then
      err "Service installation requires Linux with systemd. Re-run with --no-install on $operating_system."
    fi

    need_cmd systemctl
  fi

  verbose_ship
  verbose "Root installation path: $opt_path"

  # The database goes first, so it is already listening by the time the frontend
  # and agent come up pointing at it.
  if [ "$opt_database" = 'true' ]; then
    install_database
  fi

  if [ "$opt_frontend" = 'true' ]; then
    install_frontend
  fi

  if [ "$opt_agent" = 'true' ]; then
    install_agent
  fi

  if [ "$opt_logsh" = 'true' ]; then
    install_logsh
  fi

  if [ "$installs_a_service" = 'true' ]; then
    write_uninstall
  fi

  info "Installation complete."
  if [ "$opt_database" = 'true' ] && [ "$database_config_updated" = 'true' ]; then
    info "Your database is accessible at $opt_backend_url"
    if [ "$database_password_updated" = 'true' ]; then
      info "    Username: admin"
      info "    Password: $opt_database_password"
      info "You should probably change this password. You can also find it in \"$opt_path/database/appsettings.json\"."
    fi
  fi
  if [ "$opt_frontend" = 'true' ]; then
    if systemctl is-active --quiet "logship-frontend"; then
      info "Your frontend is accessible at $opt_site_root"
    fi
  fi
  if [ "$opt_agent" = 'true' ]; then
    info "Agent shipping to $opt_backend_url (account $opt_account)."
    info "Review/edit the agent config at \"${cyan}$opt_path/agent/appsettings.json${normal}\"."
    if [ -z "$opt_noinstall" ]; then
      info "Then start the agent with \"${cyan}sudo systemctl start logship-agent${normal}\"."
    fi
  fi
  if [ "$opt_logsh" = 'true' ] && [ -z "$opt_noinstall" ]; then
    # A binary outside PATH silently looks like a failed install, so say so.
    if check_cmd logsh; then
      info "Run \"${cyan}logsh --help${normal}\" to get started."
    else
      info "${bold}${yellow}Warning:${normal} \"$opt_bin_dir\" is not on your PATH. Add it, or run \"$opt_bin_dir/logsh\" directly."
    fi
  fi
  if ! is_local_url "$opt_backend_url"; then
    # A remote backend over plain http sends logs (and any registration token)
    # unencrypted, and a forgotten https:// silently points at the wrong port.
    case "$opt_backend_url" in
    http://*)
      info "${bold}${yellow}Warning:${normal} traffic to $opt_backend_url is unencrypted. If the backend is behind TLS, re-run with --hostname set to its https:// URL."
      ;;
    esac
    info "If you'd like to make your instance externally accessible, see https://docs.logship.io/database/v0.0.1/config/#backend for security guidance"
  fi
}

main "$@" || exit 1
