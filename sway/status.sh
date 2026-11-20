#!/bin/bash
# swaybar status line, JSON protocol -- see swaybar-protocol(7).
#
# Right side: gpu / temp / fans / power / battery, then the clock at the far
# right.
# Left of it: one block per live Claude Code session, fed by the state files
# that ~/.claude/hooks/agent-state.sh writes. Those hooks send SIGUSR1 here,
# so agent state redraws instantly while the battery is still only sampled
# once a minute.
#
#   left click  -- focus that session's terminal
#   middle click -- dismiss that session's block
#   right click  -- dismiss every finished session
#
# Left click on the clock / stats block opens the `mon` monitor, or closes
# it if it is already open.
#
# Left of the stats: one "[BTC $62,828 -0.4%]" block per Yahoo Finance symbol
# in QUOTES. Stocks show the change since the previous close, crypto since
# 00:00 UTC. A rise shows in green. Left click refetches that quote. Dimmed
# when its last good fetch is older than QUOTE_STALE (offline, API down).
# Shown, and fetched, only in trader mode (swaybar-mode trader).

STATE_DIR="${XDG_RUNTIME_DIR:-/tmp}/claude-agents"
INDICATOR_OFF="${XDG_CONFIG_HOME:-$HOME/.config}/agent-indicator.off"
MODE_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/swaybar-mode"  # see swaybar-mode
PIDFILE="${XDG_RUNTIME_DIR:-/tmp}/swaystatus.pid"
SAMPLE=60      # seconds between battery samples
RETRY=2        # resample interval inside the fast window below
FAST=30        # seconds of fast sampling after start / plug / unplug
MAX_AGENTS=6   # agent blocks before the rest collapse into "+N"
# Yahoo symbols, left to right (nvda, eni.mi, eth-eur); ":LABEL" renames a
# block. Quote an entry whose label has & or spaces: '^gspc:S&P 500'.
QUOTES=(btc-usd mstr ant ^gspc:SP500)
QUOTE_DIR="${XDG_RUNTIME_DIR:-/tmp}/swaybar-quotes"
QUOTE_EVERY=120    # seconds between fetches of each quote
QUOTE_STALE=600    # older than this -> shown dimmed, without the change

C_BUSY="#d8a657"   # working
C_WAIT="#ea6962"   # wants your input
C_DONE="#a9b665"   # finished
C_IDLE="#7c6f64"   # open but idle

main_pid=$$
echo "$main_pid" > "$PIDFILE"
trap 'rm -f "$PIDFILE"' EXIT

nudged=0
trap 'nudged=1' USR1   # interrupts the sleep below -> instant redraw
replug=0
trap 'replug=1' USR2   # charger came or went, or resume -> resample right away

# Fetch one Yahoo Finance quote into QUOTE_DIR/<symbol> as
# "<epoch>\t<BTC>\t<$62,828>\t<+0.6%>\t<pre|post|>", then ask the main loop
# for a redraw. Run it in the background with stdout on /dev/null: stdout is
# the bar. A failed fetch leaves the old file in place.
#
# In session: the regular price and its change. Outside it: fulldayPrice, the
# latest pre/after-hours trade, against the last regular close, tagged "pre"
# inside Yahoo's pre-market window and "post" otherwise -- so after hours,
# overnight and weekends keep the last after-hours price. Crypto has no
# pre/post (hasPrePostMarketData false); without that guard its "session",
# which ends at 23:59 UTC, would earn it a "post" for a minute every night.
fetch_quote() {
  local q=$1 json row tmp
  # Yahoo turns away requests without a browser-ish User-Agent.
  json=$(curl -fsS -m 10 -A 'Mozilla/5.0' \
    "https://query1.finance.yahoo.com/v8/finance/chart/${q^^}?interval=1d&range=1d" \
    2>/dev/null) || return
  # Label: the symbol, or for a crypto pair its coin ("BTC-USD" -> "BTC").
  row=$(jq -r --arg q "${q^^}" '.chart.result[0].meta
    | select(.regularMarketPrice != null)
    | (.symbol // $q) as $sym
    | (if .instrumentType == "CRYPTOCURRENCY" then $sym | split("-")[0]
       else $sym end) as $label
    | (if .instrumentType == "INDEX" then ""   # points, not money
       else {USD: "$", EUR: "€", GBP: "£"}[.currency] // ((.currency // "") + " ")
       end) as $cur
    | (.currentTradingPeriod // {}) as $p | now as $t
    | (if .hasPrePostMarketData != true or .fulldayPrice == null then ""
       elif $p.regular and $t >= $p.regular.start and $t < $p.regular.end then ""
       elif $p.pre and $t >= $p.pre.start and $t < $p.pre.end then "pre"
       else "post" end) as $tag
    | (if $tag == "" then
         [.regularMarketPrice,
          (.regularMarketChangePercent
            // ((.regularMarketPrice / .chartPreviousClose - 1) * 100))]
       else
         [.fulldayPrice,
          (.fulldayChangePercent
            // ((.fulldayPrice / .regularMarketPrice - 1) * 100))]
       end) as [$price, $chg]
    | [$label, $price, $chg, $cur, (if $price >= 1000 then 0 else 2 end), $tag]
    | @tsv' <<<"$json" 2>/dev/null)
  [ -n "$row" ] || return
  # fields: label, price, change %, currency symbol, decimals, session tag.
  # Whole units from 1,000 up ($61,433), cents below ($86.13).
  # C locale: LC_NUMERIC here is it_IT, which would print "-0,6%".
  # Thousands grouped by hand, since %'d also depends on the locale.
  row=$(LC_ALL=C awk -F'\t' '{
    s = sprintf("%." $5 "f", $2); i = s; d = ""
    if ((k = index(s, ".")) > 0) { i = substr(s, 1, k - 1); d = substr(s, k) }
    g = ""
    while (length(i) > 3) { g = "," substr(i, length(i) - 2) g; i = substr(i, 1, length(i) - 3) }
    c = $3   # under 0.05% either way is "0.0%": no sign, no colour
    ch = (c > -0.05 && c < 0.05) ? "0.0%" : sprintf("%+.1f%%", c)
    printf "%s\t%s%s%s%s\t%s\t%s", $1, $4, i, g, d, ch, $6 }' <<<"$row")
  mkdir -p "$QUOTE_DIR" || return
  tmp=$(mktemp "$QUOTE_DIR/.$q.XXXXXX") || return
  if printf '%(%s)T\t%s\n' -1 "$row" > "$tmp"; then
    mv -f "$tmp" "$QUOTE_DIR/$q"
    kill -USR1 "$main_pid" 2>/dev/null
  else
    rm -f "$tmp"
  fi
}

# Consume click events on stdin. Never writes to stdout; asks the main loop
# for a redraw by signalling it.
read_clicks() {
  local line name inst btn con f st
  while IFS= read -r line; do
    line=${line#"["}
    line=${line#","}
    [ -n "$line" ] || continue
    # \x1f, not a tab: bash merges adjacent tabs, so a block without an
    # instance would shift the button into the instance field.
    IFS=$'\x1f' read -r name inst btn < <(
      jq -r '[.name // "", .instance // "", (.button // 0 | tostring)] | join("\u001f")' \
        <<<"$line" 2>/dev/null)
    if [ "$name" = sys ]; then
      [ "$btn" = 1 ] && { swaymsg -q '[app_id="^local\.mon$"] kill' ||
        setsid -f ghostty --class=local.mon --window-width=24 --window-height=6 \
          -e "$HOME/.local/bin/mon" \
          </dev/null >/dev/null 2>&1; }
      continue
    fi
    if [ "$name" = quote ]; then
      [ "$btn" = 1 ] && [ -n "$inst" ] && fetch_quote "$inst" </dev/null >/dev/null 2>&1 &
      continue
    fi
    [ "$name" = claude ] || continue
    case $btn in
      1)
        con=""
        [ -f "$STATE_DIR/$inst" ] && IFS=$'\t' read -r st con < <(
          cut -f1,3 "$STATE_DIR/$inst" 2>/dev/null)
        [ "$con" = - ] && con=
        [ -n "$con" ] && swaymsg "[con_id=$con] focus" >/dev/null 2>&1
        ;;
      2)
        rm -f "$STATE_DIR/$inst"
        ;;
      3)
        for f in "$STATE_DIR"/*; do
          [ -f "$f" ] || continue
          IFS=$'\t' read -r st _ < "$f" || continue
          [ "$st" = done ] && rm -f "$f"
        done
        ;;
    esac
    kill -USR1 "$main_pid" 2>/dev/null
  done
}

# Process state letter from /proc: R running, S sleeping, T stopped.
proc_state() {
  sed 's/.*) //' "/proc/$1/stat" 2>/dev/null | cut -d' ' -f1
}

# A bar block stands for an interactive session you could switch to. Everything
# else sharing the binary name is infrastructure or a viewer: `claude daemon
# run` (where a --bg job lives, reparented to init and outliving every session),
# `claude agents`, mcp, plugin, update. Only `attach` opens a real session.
# NOTE: this predicate is duplicated in ~/.local/bin/agent-state -- keep both
# copies in step.
NOT_SESSION_claude='agents|attach|auth|auto-mode|daemon|doctor|gateway|import|install|kill|logs|mcp|plugin|plugins|project|respawn|rm|setup-token|stop|ultrareview|update|upgrade'
NOT_SESSION_agy='agent|agents|changelog|help|install|mcp|mic-serve|models|plugin|plugins|update'

is_session() {
  local pid=$1 comm bad arg1 a
  local -a args=()
  # an interactive session's stdin is its terminal
  case $(readlink "/proc/$pid/fd/0" 2>/dev/null) in /dev/pts/*) ;; *) return 1 ;; esac
  comm=$(cat "/proc/$pid/comm" 2>/dev/null) || return 1
  case $comm in
    claude) bad=$NOT_SESSION_claude ;;
    agy)    bad=$NOT_SESSION_agy ;;
    *)      return 1 ;;
  esac
  mapfile -d '' -t args < "/proc/$pid/cmdline" 2>/dev/null || return 1
  arg1=${args[1]:-}
  case $arg1 in
    ''|-*) ;;                                        # bare or flags: a session
    *) [[ $arg1 =~ ^($bad)$ ]] && return 1 ;;        # a management subcommand
  esac
  for a in "${args[@]}"; do                          # print mode is a one-shot
    case $a in -p|--print) return 1 ;; esac
  done
  return 0
}

# True when this process runs inside another agent -- a daemon or nested
# `claude -p` is that session's helper, not a session of its own.
has_agent_ancestor() {
  local q i c
  q=$(awk '/^PPid:/{print $2; exit}' "/proc/$1/status" 2>/dev/null)
  for i in $(seq 1 8); do
    [ -n "$q" ] && [ "$q" != 0 ] && [ -r "/proc/$q/comm" ] || return 1
    c=$(cat "/proc/$q/comm" 2>/dev/null)
    case $c in claude|agy) return 0 ;; esac
    q=$(awk '/^PPid:/{print $2; exit}' "/proc/$q/status" 2>/dev/null)
  done
  return 1
}

# Sessions that predate the hooks -- or a cleared state dir -- never fire an
# event, so the bar would never learn they exist. Read them off the process
# table instead: /proc gives the cwd for the label, and a session owns a
# terminal while helper processes do not. Slow path only; a normally started
# session registers itself via its SessionStart hook.
discover_agents() {
  local d pid comm tty cwd label
  [ -d "$STATE_DIR" ] || return
  for d in /proc/[0-9]*; do
    comm=$(cat "$d/comm" 2>/dev/null) || continue
    case $comm in claude|agy) ;; *) continue ;; esac
    pid=${d##*/}
    [ -e "$STATE_DIR/$comm:$pid" ] && continue
    is_session "$pid" || continue
    [ "$(proc_state "$pid")" = T ] && continue
    has_agent_ancestor "$pid" && continue
    cwd=$(readlink "$d/cwd" 2>/dev/null)
    label=${cwd##*/}
    label=${label//[^A-Za-z0-9._-]/_}
    [ -n "$label" ] || label=$pid
    printf 'ready\t%s\t-\t%s\t0\n' "$pid" "$label" > "$STATE_DIR/$comm:$pid" 2>/dev/null
  done
}

# Background jobs (claude --bg) run under the daemon with no terminal, so the
# /proc sweep above cannot see them. The daemon's roster maps each job to its
# repl pid, and the job's own state.json carries live state. A pre-warmed spare
# worker has no state.json -- that is what keeps it off the bar.
discover_bg_jobs() {
  local roster="$HOME/.claude/daemon/roster.json" short pid cwd st label
  [ -r "$roster" ] || return
  [ -d "$STATE_DIR" ] || return
  while IFS=$'\t' read -r short pid cwd; do
    [ -n "$short" ] && [ -n "$pid" ] || continue
    [ -f "$HOME/.claude/jobs/$short/state.json" ] || continue
    [ -d "/proc/$pid" ] || continue
    [ -e "$STATE_DIR/bg:$short" ] && continue
    st=$(jq -r '.state // ""' "$HOME/.claude/jobs/$short/state.json" 2>/dev/null)
    case $st in
      working) st=busy ;;
      blocked) st=wait ;;
      *)       st=ready ;;
    esac
    label=${cwd%/}
    label=${label##*/}
    label=${label//[^A-Za-z0-9._-]/_}
    [ -n "$label" ] || label=$short
    printf '%s\t%s\t-\t%s\t0\n' "$st" "$pid" "$label" > "$STATE_DIR/bg:$short"
  done < <(jq -r '.workers | to_entries[] |
    [.key, (.value.replPid // .value.pid // empty), (.value.cwd // "")] | @tsv' "$roster" 2>/dev/null)
}

# pts number of a session, used to tell same-directory sessions apart.
tty_of() {
  local t
  t=$(readlink "/proc/$1/fd/0" 2>/dev/null)
  t=${t##*/}
  case $t in [0-9]*) printf '%s' "$t" ;; esac
}

# One JSON block per session, most urgent first, capped at MAX_AGENTS.
agent_blocks() {
  [ -e "$INDICATOR_OFF" ] && return   # hidden from the ags control center
  local f sid st pid con label n txt e col icon tag t
  local -a rows=() want=() busy=() fini=() idle=() ordered=()
  local -A dupe=()

  [ -d "$STATE_DIR" ] || return
  for f in "$STATE_DIR"/*; do
    [ -f "$f" ] || continue
    IFS=$'\t' read -r st pid con label n < "$f" || continue
    [ "$pid" = - ] && pid=
    [ "$con" = - ] && con=
    [ "$label" = - ] && label=
    if [ -n "$pid" ] && [ ! -d "/proc/$pid" ]; then
      rm -f "$f" "$STATE_DIR/.locks/${f##*/}"   # gone, end event or not
      continue
    fi
    # suspended with Ctrl+Z: parked, not pending. Keep the file so resuming
    # brings the block back with its window id still attached.
    [ -n "$pid" ] && [ "$(proc_state "$pid")" = T ] && continue
    sid=${f##*/}
    [ -n "$label" ] || label=${sid#*:}
    [ -n "$n" ] || n=0
    rows+=("$sid|$st|$pid|$label|$n")
    dupe["${sid%%:*}/$label"]=$(( ${dupe["${sid%%:*}/$label"]:-0} + 1 ))
  done

  for e in "${rows[@]}"; do
    IFS='|' read -r sid st pid label n <<<"$e"
    # file name is "<source>:<pid>" -- c = claude code, a = antigravity
    case ${sid%%:*} in
      claude) tag=c ;;
      agy)    tag=a ;;
      bg)     tag=bg ;;
      *)      tag=${sid:0:1} ;;
    esac
    t=""
    [ "${dupe["${sid%%:*}/$label"]:-1}" -gt 1 ] && [ -n "$pid" ] && t=$(tty_of "$pid")
    if [ -n "$t" ]; then
      # several sessions in one directory render identically: name the tty too
      [ ${#label} -gt 7 ] && label="${label:0:6}…"
      label="$label#$t"
    else
      [ ${#label} -gt 10 ] && label="${label:0:9}…"
    fi
    label="$tag:$label"
    case $st in
      wait) want+=("$sid|$C_WAIT|?|$label|$n") ;;
      busy) busy+=("$sid|$C_BUSY|▶|$label|$n") ;;
      done) fini+=("$sid|$C_DONE|✓|$label|$n") ;;
      *)    idle+=("$sid|$C_IDLE|·|$label|$n") ;;
    esac
  done

  ordered=("${want[@]}" "${busy[@]}" "${fini[@]}" "${idle[@]}")
  local total=${#ordered[@]} shown=0
  for e in "${ordered[@]}"; do
    [ "$shown" -ge "$MAX_AGENTS" ] && break
    IFS='|' read -r sid col icon label n <<<"$e"
    txt="$icon$label"
    [ "$n" -gt 0 ] && txt="$txt·$n"
    printf '{"name":"claude","instance":"%s","full_text":"%s","short_text":"%s","color":"%s","separator":false,"separator_block_width":10},' \
      "$sid" "$txt" "$icon" "$col"
    shown=$((shown + 1))
  done
  if [ "$total" -gt "$shown" ]; then
    printf '{"name":"claude","instance":"more","full_text":"+%s","color":"%s","separator":false,"separator_block_width":10},' \
      "$((total - shown))" "$C_IDLE"
  fi
}

# Resolve static paths and values once at startup
TEMP_FILE=$(grep -l "k10temp" /sys/class/hwmon/hwmon*/name 2>/dev/null | head -n 1 | sed 's/name/temp1_input/')
ASUS_HWMON=""
for d in /sys/class/hwmon/hwmon*; do
  if [ -r "$d/name" ] && [ "$(<"$d/name")" = "asus" ]; then
    ASUS_HWMON="$d"
    break
  fi
done
gpu_mode=$(supergfxctl -g 2>/dev/null)
if [ -n "$gpu_mode" ]; then
  gpu_char=${gpu_mode:0:1}
  gpu="[${gpu_char,,}] "
else
  gpu=""
fi

printf '{"version":1,"click_events":true}\n[\n'

# Bash points a background job's stdin at /dev/null in a non-interactive
# shell, so hand the reader an explicit duplicate of the bar's event stream.
exec 3<&0
read_clicks <&3 &

# Plugging or unplugging a charger raises a uevent on ACAD or the USB-C
# supply; turn that into a resample instead of waiting out SAMPLE. BAT1's own
# events are skipped: they also fire on routine capacity updates.
watch_power() {
  local line
  udevadm monitor --udev --subsystem-match=power_supply 2>/dev/null |
    while IFS= read -r line; do
      case $line in
        UDEV*/power_supply/BAT*) ;;
        UDEV*) kill -USR2 "$main_pid" 2>/dev/null || break ;;
      esac
    done
}
command -v udevadm >/dev/null && watch_power </dev/null &

# `sleep` stops counting while suspended, so after a resume the bar would keep
# the old time until the nap ran out. logind's PrepareForSleep(false) marks the
# resume. USR2, not USR1: a charge reading from before the suspend says
# nothing about which way the current flows now.
watch_sleep() {
  local line
  gdbus monitor --system --dest org.freedesktop.login1 \
    --object-path /org/freedesktop/login1 2>/dev/null |
    while IFS= read -r line; do
      case $line in
        *PrepareForSleep\ \(false*) kill -USR2 "$main_pid" 2>/dev/null || break ;;
      esac
    done
}
command -v gdbus >/dev/null && watch_sleep </dev/null &

declare -A q_try=()   # last fetch attempt per quote, epoch
prev_charge=""
prev_status=""
trend=""
fast_until=0
last_sample=0
right=""
sep=""

while true; do
  nudged=0
  printf -v now '%(%s)T' -1

  # A charger change makes the old charge reading meaningless for direction.
  if [ "$replug" = 1 ]; then
    replug=0
    prev_charge="" trend="" last_sample=0
    fast_until=$((now + FAST))
  fi

  if [ $((now - last_sample)) -ge "$SAMPLE" ]; then
    cap=$(cat /sys/class/power_supply/BAT1/capacity 2>/dev/null)
    status=$(cat /sys/class/power_supply/BAT1/status 2>/dev/null)
    # Also covers bar start (prev_status empty) and a missed uevent.
    if [ "$status" != "$prev_status" ]; then
      prev_charge="" trend=""
      fast_until=$((now + FAST))
    fi
    prev_status=$status

    # Instantaneous power: current_now x voltage_now at the moment of sampling.
    curr_charge=$(cat /sys/class/power_supply/BAT1/charge_now 2>/dev/null)
    voltage=$(cat /sys/class/power_supply/BAT1/voltage_now 2>/dev/null)
    current=$(cat /sys/class/power_supply/BAT1/current_now 2>/dev/null)
    power=$(awk -v cur="$current" -v vol="$voltage" \
      'BEGIN { if(cur>0) printf "%.1fW", (cur * vol) / 1000000000000 }')

    # The EC reports "Charging" whenever a charger is attached, even one too
    # weak to cover the load (a 5 V USB-C brick), and current_now is unsigned.
    # So only the charge counter tells which way the current flows. It moves in
    # 1 mAh steps, so the last direction it moved in stands until it moves again.
    if [ -n "$prev_charge" ] && [ -n "$curr_charge" ]; then
      if [ "$curr_charge" -gt "$prev_charge" ]; then
        trend=up
      elif [ "$curr_charge" -lt "$prev_charge" ]; then
        trend=down
      fi
    fi
    prev_charge="$curr_charge"

    if [ -n "$TEMP_FILE" ] && [ -f "$TEMP_FILE" ]; then
      raw_temp=$(cat "$TEMP_FILE" 2>/dev/null)
      temp="$((raw_temp / 1000))° "
    else
      temp=""
    fi

    f_cpu=0 f_gpu=0 f_mid=0 max_fan=0
    if [ -n "$ASUS_HWMON" ] && [ -d "$ASUS_HWMON" ]; then
      read -r f_cpu < "$ASUS_HWMON/fan1_input" 2>/dev/null || f_cpu=0
      read -r f_gpu < "$ASUS_HWMON/fan2_input" 2>/dev/null || f_gpu=0
      read -r f_mid < "$ASUS_HWMON/fan3_input" 2>/dev/null || f_mid=0
      max_fan=$f_cpu
      [ "${f_gpu:-0}" -gt "$max_fan" ] && max_fan=$f_gpu
      [ "${f_mid:-0}" -gt "$max_fan" ] && max_fan=$f_mid
    fi

    if [ "$max_fan" -le 0 ]; then
      fans="off "
    else
      fans="${max_fan}rpm "
    fi

    if [ "$status" = "Charging" ] && [ "$trend" = down ]; then
      plus="!"   # plugged in, but still losing charge
    elif [ "$status" = "Charging" ] && [ "$trend" = up ]; then
      plus="+"
    elif [ "$status" = "Charging" ] && [ "$now" -ge "$fast_until" ]; then
      plus="+"   # counter flat for the whole fast window: charger covers load
    else
      plus=""
    fi

    pwr_str=""
    [ -n "$power" ] && pwr_str="$power "
    # temp / fans / watts grouped as "[32° off 9.5W]"; fans is never empty
    stats="$temp$fans$pwr_str"
    right="$gpu[${stats% }]"

    last_sample=$now
    # Sample fast for a while after start or a charger change, so the counter
    # gets to move and the marker settles within seconds.
    [ "$now" -lt "$fast_until" ] && last_sample=$((now - SAMPLE + RETRY))
    discover_agents
    discover_bg_jobs
  fi

  printf -v clock '%(%H:%M)T' -1
  # battery and clock grouped as "[+62% 09:20]"; no battery -> just the clock
  batclock="[${cap:+$plus$cap% }$clock]"

  # standard | minimal | trader, written by ~/.local/bin/swaybar-mode, which
  # nudges us with USR1. Missing or unknown -> standard.
  mode=standard
  [ -r "$MODE_FILE" ] && read -r mode < "$MODE_FILE"

  if [ "$mode" = minimal ]; then
    printf '%s[{"name":"sys","full_text":"%s","separator":false,"separator_block_width":12}]\n' \
      "$sep" "$batclock"
  else
    if [ -f /etc/systemd/logind.conf.d/ignore-lid-switch.conf ]; then
      lid='{"full_text":"[ lid disabled ]","color":"'"$C_WAIT"'","separator":false,"separator_block_width":14},'
    else
      lid=""
    fi

    # Trader mode only: elsewhere the list is empty, so nothing is fetched.
    # Checked on every render, so the first wake after a resume refetches
    # (the file's epoch is wall-clock). curl -m 10 < the 60 s retry gap, so
    # two fetches from here never overlap.
    quotes="" shown=()
    [ "$mode" = trader ] && shown=("${QUOTES[@]}")
    for e in "${shown[@]}"; do
      q=${e%%:*}                      # "^gspc:SP500" -> symbol "^gspc" ...
      q_name=""
      [[ $e == *:* ]] && q_name=${e#*:}   # ... and label "SP500"
      q_ts=0 q_lbl="" q_p="" q_c="" q_tag=""
      [ -r "$QUOTE_DIR/$q" ] &&
        IFS=$'\t' read -r q_ts q_lbl q_p q_c q_tag < "$QUOTE_DIR/$q"
      q_lbl=${q_name:-${q_lbl:-${q^^}}}
      q_lbl=${q_lbl//&/"&amp;"}       # pango markup: "S&P" would break the block
      q_tag=${q_tag:+ $q_tag}   # " pre" / " post" after the change, or nothing
      if [ $((now - ${q_ts:-0})) -ge "$QUOTE_EVERY" ] &&
         [ $((now - ${q_try[$q]:-0})) -ge 60 ]; then
        fetch_quote "$q" </dev/null >/dev/null 2>&1 &
        q_try[$q]=$now
      fi
      [ -n "$q_p" ] || continue
      if [ $((now - ${q_ts:-0})) -ge "$QUOTE_STALE" ]; then
        printf -v q_blk '{"name":"quote","instance":"%s","full_text":"[%s %s%s]","color":"%s","markup":"pango","separator":false,"separator_block_width":14},' \
          "$q" "$q_lbl" "$q_p" "$q_tag" "$C_IDLE"
      else
        # a rise in green; a fall or no change stays in the plain bar colour
        case $q_c in
          -*|0.0%) q_txt="[$q_lbl $q_p $q_c$q_tag]" ;;
          *)       q_txt="[$q_lbl $q_p <span foreground='$C_DONE'>$q_c</span>$q_tag]" ;;
        esac
        printf -v q_blk '{"name":"quote","instance":"%s","full_text":"%s","markup":"pango","separator":false,"separator_block_width":14},' \
          "$q" "$q_txt"
      fi
      quotes+=$q_blk
    done

    printf '%s[%s%s%s{"name":"sys","full_text":"%s %s","separator":false,"separator_block_width":12}]\n' \
      "$sep" "$(agent_blocks)" "$lid" "$quotes" "$right" "$batclock"
  fi
  sep=","

  # A nudge that landed while rendering would otherwise wait out the sleep.
  [ "$nudged" = 1 ] || [ "$replug" = 1 ] && continue

  # Wake for the next battery sample or the next minute, whichever comes
  # first: the sample falls on whatever second the bar started at, and the
  # clock must turn over on :00. EPOCHREALTIME follows LC_NUMERIC (a comma
  # under it_IT), so strip either separator to get microseconds.
  us=${EPOCHREALTIME//[.,]/}
  t=$((us / 1000000))
  remain=$((last_sample + SAMPLE - t))
  [ "$remain" -lt 1 ] && remain=1
  [ "$remain" -gt "$SAMPLE" ] && remain=$SAMPLE
  to_min=$((60000000 - us % 60000000))
  if [ "$to_min" -lt $((remain * 1000000)) ]; then
    printf -v nap '%d.%06d' $((to_min / 1000000)) $((to_min % 1000000))
  else
    nap=$remain
  fi

  sleep "$nap" &
  sp=$!
  wait "$sp" 2>/dev/null
  kill "$sp" 2>/dev/null
done
