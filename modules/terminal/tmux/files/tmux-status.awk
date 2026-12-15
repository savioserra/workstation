# The pane stream's program-status events: one line per OSC 7501 report and
# per OSC 133;A prompt mark. Records end at ESC or BEL — the sequence
# terminators — so an event is read as soon as its sequence completes; a body
# whose sequence is cut by anything else never becomes an event; every event
# is flushed.
#
# A tmux passthrough wrapper (ESC P tmux; … ESC \) doubles every ESC of its
# payload: inside it an empty record between two ESCs is one payload ESC, and
# the payload's own ST arrives as ESC ESC \.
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
  in_dcs = 0
  after_payload_esc = 0
  prev_rt = ""
}

{
  rec = $0
  rt = RT

  # the wrapper's introducer: ESC P tmux; ESC
  if (in_dcs == 0 && rt == "\033" && substr(rec, 1, 6) == "Ptmux;") {
    in_dcs = 1
    pending_kind = ""
    pending_body = ""
    after_payload_esc = 0
    prev_rt = rt
    next
  }

  # a doubled ESC of the payload: an empty record between two ESCs
  if (in_dcs == 1 && rec == "" && rt == "\033" && prev_rt == "\033") {
    after_payload_esc = 1
    prev_rt = rt
    next
  }

  if (pending_kind != "") {
    if (substr(rec, 1, 1) == "\\" && pending_body != "?") emit(pending_kind, pending_body)
    pending_kind = ""
    pending_body = ""
  }

  # the wrapper's terminator: a plain ESC followed by \
  if (in_dcs == 1 && after_payload_esc == 0 && substr(rec, 1, 1) == "\\") {
    in_dcs = 0
    prev_rt = rt
    next
  }

  if (substr(rec, 1, 6) == "]7501;") {
    kind = "report"
    body = substr(rec, 7)
  } else if (substr(rec, 1, 6) == "]133;A") {
    kind = "prompt"
    body = ""
  } else {
    prev_rt = rt
    after_payload_esc = 0
    next
  }

  if (rt == "\007") {
    if (body != "?") emit(kind, body)
  } else if (rt == "\033") {
    pending_kind = kind
    pending_body = body
  }
  prev_rt = rt
  after_payload_esc = 0
}
