# Shells spawned by long-lived servers (herdr) inherit the SWAYSOCK of the sway
# session the server was started under. After logging out and back in, that
# socket is gone and swaymsg (called by CachyOS done.fish at startup) prints
# "Unable to connect to .../sway-ipc.*.sock". Point it at the live sway instead.
if set -q SWAYSOCK
    set -l pid (string match -rg '\.(\d+)\.sock$' -- $SWAYSOCK)
    if not test -S "$SWAYSOCK"; or not test -d /proc/$pid
        set -e SWAYSOCK
        set -e I3SOCK
        for sock in /run/user/(id -u)/sway-ipc.(id -u).*.sock
            set pid (string match -rg '\.(\d+)\.sock$' -- $sock)
            if test -d /proc/$pid
                set -gx SWAYSOCK $sock
                set -gx I3SOCK $sock
                break
            end
        end
    end
end
