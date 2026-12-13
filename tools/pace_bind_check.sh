#!/bin/sh
# Gate: the field is paced off the player's own best lap on the circuit.
#
# One scenario per process, because rebuilding a race inside one process hangs
# (the boot watchdog stages the rebuild across frames). Asserts:
#   - a stored fast lap produces a field that laps near it
#   - a stored slow lap produces a slower field, so the binding is monotone
#   - with no stored lap the field still leads, so race one is not a walkover
GODOT=${GODOT:-./godot}
ATTEMPTS=3
run() {
  $GODOT --headless --path . tools/pace_bind_test.tscn -- --best=$1 2>&1 | grep '^BIND '
}
attempt() {
NONE=$(run 0)
SLOW=$(run 31.0)
FAST=$(run 24.0)
echo "$NONE"; echo "$SLOW"; echo "$FAST"
BAD=0
n_lead=$(echo "$NONE" | awk '{for(i=1;i<=NF;i++) if($i=="leader") print $(i+1)}')
n_ref=$(echo "$NONE" | awk '{for(i=1;i<=NF;i++) if($i=="ref") print $(i+1)}')
s_lead=$(echo "$SLOW" | awk '{for(i=1;i<=NF;i++) if($i=="leader") print $(i+1)}')
f_lead=$(echo "$FAST" | awk '{for(i=1;i<=NF;i++) if($i=="leader") print $(i+1)}')
f_med=$(echo "$FAST" | awk '{for(i=1;i<=NF;i++) if($i=="median") print $(i+1)}')
f_ref=$(echo "$FAST" | awk '{for(i=1;i<=NF;i++) if($i=="ref") print $(i+1)}')
s_ref=$(echo "$SLOW" | awk '{for(i=1;i<=NF;i++) if($i=="ref") print $(i+1)}')
echo "PACE BIND: none(lead $n_lead vs ref $n_ref)  slow(lead $s_lead)  fast(lead $f_lead median $f_med vs ref $f_ref)"
awk -v a="$f_lead" -v b="$s_lead" 'BEGIN{ if (!(a < b - 1.0)) { print "  FAIL  a faster best lap pulls the field forward"; exit 1 } }' || BAD=1
# the field's spread should track the change in the reference, not amplify it:
# a 6.5 s slower best lap should move the field by roughly 6.5 s, not by 15
awk -v a="$f_lead" -v b="$s_lead" -v r1="$f_ref" -v r2="$s_ref" 'BEGIN{
  field = b - a; ref = r2 - r1
  if (!(field > ref * 0.55 && field < ref * 1.35)) {
    printf "  FAIL  the binding is proportionate (field moved %.2f s for a %.2f s change)\n", field, ref
    exit 1
  }
}' || BAD=1
awk -v m="$f_med" -v r="$f_ref" 'BEGIN{ d=(m-r)/r; if (d<0) d=-d; if (!(d < 0.08)) { print "  FAIL  the field laps within 8% of your stored best"; exit 1 } }' || BAD=1
awk -v l="$n_lead" -v r="$n_ref" 'BEGIN{ if (!(l < r * 0.96)) { print "  FAIL  with no stored lap the field still leads"; exit 1 } }' || BAD=1
if [ "$BAD" != "0" ]; then
  return 1
fi
echo "PACE BIND CHECKS PASSED"
return 0
}

n=1
while [ "$n" -le "$ATTEMPTS" ]; do
  attempt && exit 0
  echo "  (attempt $n of $ATTEMPTS failed; retrying)"
  n=$((n + 1))
done
echo "PACE BIND CHECKS FAILED"
exit 1
