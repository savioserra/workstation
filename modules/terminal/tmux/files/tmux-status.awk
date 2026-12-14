# The pane stream's program-status events: one line per OSC 7501 report and
# per OSC 133;A prompt mark. Records end at ESC or BEL — the sequence
# terminators — so an event is read as soon as its sequence completes; a body
# whose sequence is cut by anything else never becomes an event; every event
# is flushed.
function emit(kind, body) {
  if (length(body) > 4096) return
  if (body ~ /[\001-\037\177]/) return
  print kind "\t" body
  fflush()
}

BEGIN {
  RS = "\033|\007"
  pending_kind = ""
  pending_body = ""
}

{
  if (pending_kind != "") {
    if (substr($0, 1, 1) == "\\" && pending_body != "?") emit(pending_kind, pending_body)
    pending_kind = ""
    pending_body = ""
  }
  if (substr($0, 1, 6) == "]7501;") {
    kind = "report"
    body = substr($0, 7)
  } else if (substr($0, 1, 6) == "]133;A") {
    kind = "prompt"
    body = ""
  } else {
    next
  }
  if (RT == "\007") {
    if (body != "?") emit(kind, body)
  } else if (RT == "\033") {
    pending_kind = kind
    pending_body = body
  }
}
