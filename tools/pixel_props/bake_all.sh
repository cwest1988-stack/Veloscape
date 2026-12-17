# bake_all.sh "<name> <real> [opts...]" ...   -> out/<name>/px/px_<name>.glb + px.json, and a look sheet
HERE="$(cd "$(dirname "$0")" && pwd -W 2>/dev/null || pwd)"
B="$HERE/../blender/blender.exe"
for spec in "$@"; do
  set -- $spec; n=$1; shift
  out="$HERE/out/$n/px/px_$n.glb"
  j=$("$B" --background --factory-startup --python "$HERE/px_bake.py" -- "$HERE/out/$n/model.glb" "$out" "$@" 2>&1 | grep -E "PXJSON|Traceback|Error" | sed 's/^PXJSON //')
  echo "$n $j"
  echo "$j" | grep -q px_texels && echo "$j" > "$HERE/out/$n/px/px.json"
  "$B" --background --factory-startup --python "$HERE/look.py" -- "$out" "$HERE/out/$n/pk" 300 >/dev/null 2>&1
done
