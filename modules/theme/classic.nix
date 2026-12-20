# The vendored OpenCode Classic document (`files/opencode-classic.json`) as a
# workstation palette: `doc: { mode }: palette`, a function the themes import —
# no module, no option.
# | Reference | Root |
# | --- | --- |
# | `$hue.…` | the mode's hue table, its aliases followed (`neutral`, `interactive`, `accent`) |
# | any other `$a.b.c` | the document's `base` UI tokens |
# | `#rrggbb` | itself |
doc:
{ mode }:
let
  segments = path: builtins.filter builtins.isString (builtins.split "\\." path);
  isRef = node: builtins.isString node && builtins.substring 0 1 node == "$";
  roots = doc.base // {
    hue = doc.${mode}.hue;
  };

  dangling = path: throw "opencode-classic: no token at ${path}";

  # one path from its root, following every reference met on the way: a leaf
  # (`"$hue.red.200"`) and an alias hop (`neutral = "$hue.gray"`) alike
  walk =
    path: node: rest:
    if isRef node then
      walk path (resolve (builtins.substring 1 (builtins.stringLength node) node)) rest
    else if rest == [ ] then
      node
    else if builtins.isAttrs node && node ? ${builtins.head rest} then
      walk path node.${builtins.head rest} (builtins.tail rest)
    else
      dangling path;

  resolve =
    path:
    let
      rest = segments path;
      head = builtins.head rest;
    in
    if roots ? ${head} then walk path roots.${head} (builtins.tail rest) else dangling path;

  feedback = kind: resolve "text.feedback.${kind}.base";
  muted = resolve "text.muted";
in
{
  accent = resolve "hue.interactive.200";
  ok = feedback "success";
  warn = feedback "warning";
  err = feedback "error";
  chrome = resolve "border.base";
  text = resolve "text.base";
  shortcut = resolve "hue.accent.200";
  selected_bg = resolve "background.action.primary.$focused";
  selected_fg = resolve "text.action.primary.$focused";
  inactive = muted;
  ramp_start = feedback "success";
  ramp_mid = feedback "warning";
  ramp_end = feedback "error";
  bg = resolve "background.base";
  inherit muted;
}
