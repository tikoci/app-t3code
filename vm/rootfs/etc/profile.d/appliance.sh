t3app() { podman exec -it app-t3code t3app "$@"; }
if [ -t 0 ] && [ -z "$APPLIANCE_GREETED" ]; then export APPLIANCE_GREETED=1; /usr/local/sbin/appliance-greeting; fi
