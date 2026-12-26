#!/bin/sh
app_dir="$(dirname "$0")"
if [ "$#" -eq 0 ]; then
    set -- "$app_dir/../../boot-ok-rom/boot.bin"
fi
exec "$app_dir/../../rd32i-sim/app/rd32i_sim" "$@"
