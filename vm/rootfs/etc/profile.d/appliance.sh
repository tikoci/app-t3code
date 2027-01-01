# Operator console greeting: where T3 is and how to pair.
t3app() { podman exec -it app-t3code t3app "$@"; }
echo; echo "T3 Code:  http://$(hostname).local:3773"
ip -4 -br addr show scope global | awk '{split($3,a,"/"); print "          http://" a[1] ":3773   (" $1 ")"}'
echo "Pair a browser:  t3app pairing"; echo
