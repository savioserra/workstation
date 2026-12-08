# SGR escapes to tmux styles; every literal # doubles first, so rendered
# text (a project's version string) never reads as a tmux style.
BEGIN { split("black red green yellow blue magenta cyan white", name, " ") }

function colour(p, k, layer,   c) {
  c = p[k] + 0
  if (c == 38 || c == 48) {
    if (p[k + 1] == 5) { used = 3; return layer "=colour" p[k + 2] }
    if (p[k + 1] == 2) { used = 5; return layer "=#" sprintf("%02x%02x%02x", p[k + 2], p[k + 3], p[k + 4]) }
    return ""
  }
  if (c == 39 || c == 49) return layer "=default"
  if (c >= 90) return layer "=bright" name[c % 10 + 1]
  return layer "=" name[c % 10 + 1]
}

{
  line = $0
  gsub(/#/, "##", line)
  out = ""
  while ((i = index(line, "\033[")) > 0) {
    out = out substr(line, 1, i - 1)
    line = substr(line, i + 2)
    j = index(line, "m")
    n = split(substr(line, 1, j - 1), p, ";")
    line = substr(line, j + 1)
    if (n == 0) { n = 1; p[1] = 0 }
    style = ""
    for (k = 1; k <= n; k += used) {
      c = p[k] + 0
      used = 1
      s = ""
      if (c == 0) s = "default"
      else if (c == 1) s = "bold"
      else if (c == 2) s = "dim"
      else if (c == 3) s = "italics"
      else if (c == 4) s = "underscore"
      else if (c == 22) s = "nobold"
      else if (c >= 30 && c <= 39 || c >= 90 && c <= 97) s = colour(p, k, "fg")
      else if (c >= 40 && c <= 49 || c >= 100 && c <= 107) s = colour(p, k, "bg")
      if (s != "") style = style (style == "" ? "" : ",") s
    }
    if (style != "") out = out "#[" style "]"
  }
  printf "%s", out line
}
