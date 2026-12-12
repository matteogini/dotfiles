#!/usr/bin/env bash
# Scale external screens that sway leaves at 1x.
#
# Sway picks scale 2 only for outputs above ~192 DPI, so 4K TVs and big 4K
# monitors (low DPI on paper, but seen from far away) come up at 1x with tiny
# text. The first time an external output shows up, give it the integer scale
# that still leaves at least 1080 logical lines: 4K -> 2, 8K -> 4, while 1080p
# and 1440p stay at 1x. Outputs with a `scale` in the sway config are skipped.
#
# It acts once per connection: a scale changed by hand stays until the screen
# is unplugged (or disabled) and plugged in again.

config=~/.config/sway/config
declare -A seen

check() {
  local -A now=()
  local name id scale1 height target
  while IFS=$'\t' read -r name id scale1 height; do
    now[$id]=1
    [[ -n ${seen[$id]} ]] && continue
    seen[$id]=1
    [[ $name == eDP* || $name == LVDS* || $name == DSI* ]] && continue
    grep -E '^\s*output\s' "$config" | grep -w scale |
      grep -qF -e "\"$id\"" -e "output $name " && continue
    target=$(( height / 1080 ))
    if [[ $scale1 == true ]] && (( target > 1 )); then
      swaymsg output "\"$id\"" scale "$target" >/dev/null
    fi
  done < <(swaymsg -r -t get_outputs | jq -r '.[] | select(.active)
    | [.name, "\(.make) \(.model) \(.serial)", (.scale == 1), .current_mode.height] | @tsv')

  # Forget unplugged outputs, so they get scaled again next time.
  for id in "${!seen[@]}"; do
    [[ -n ${now[$id]} ]] || unset "seen[$id]"
  done
}

{ echo start; swaymsg -r -m -t subscribe '["output"]'; } |
  while read -r _; do check; done
