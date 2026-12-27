# Loading the plugin after the first prompt, as zinit does with `wait`: `sched`
# sources it while the line editor waits for input. The line editor needs a
# terminal, so the shell runs in a pseudo-terminal (zpty).

function session_until() {
  # session_until <condition>: like wait_for, but also reads what the session
  # prints. zsh blocks when nobody reads its terminal.
  local REPLY
  wait_for "while zpty -r session REPLY; do :; done; $1"
}

function late_load_session() {
  # Starts an interactive zsh that sources $T/rc.zsh, then loads the plugin one
  # second later. Returns once it has loaded; no key is pressed in between.
  zmodload zsh/zpty || skip "no zsh/zpty module"
  print -r -- '
zmodload zsh/sched
late_load() { source $PLUGIN; print -r -- "rc=$?" >| $T/loaded }
sched +1 late_load' >> $T/rc.zsh
  export T TERM=xterm
  zpty -b session command zsh -f -i
  zpty -w session 'source $T/rc.zsh'
  session_until '[[ -s $T/loaded ]]'
  assert_content $T/loaded "rc=0"
}

function test_late_load_runs_immediate_callback_without_a_key_press() {
  set_appearance 1
  cat > $T/rc.zsh <<'EOF'
imm() { print -r -- "immediate $1" >> $T/calls }
def() { print -r -- "deferred $1" >> $T/calls }
export ZAC_IMMEDIATE_CALLBACK_FNC=imm ZAC_DEFERRED_CALLBACK_FNC=def
EOF
  late_load_session
  # The deferred callback may print, so it waits for the next prompt.
  assert_content $T/calls "immediate 1"

  zpty -w session 'print -r -- command >> $T/calls'
  session_until '[[ "$(<$T/calls)" == *deferred* ]]'
  assert_content $T/calls $'immediate 1\ncommand\ndeferred 1'
  zpty -d session
}

function test_late_load_callback_defined_afterwards_runs_before_next_command() {
  set_appearance 1
  cat > $T/rc.zsh <<'EOF'
export ZAC_IMMEDIATE_CALLBACK_FNC=imm
zmodload zsh/sched
sched +2 'imm() { print -r -- "immediate $1" >> $T/calls }; : >| $T/defined'
EOF
  late_load_session
  session_until '[[ -e $T/defined ]]'
  assert_no_file $T/calls

  zpty -w session 'print -r -- command >> $T/calls'
  session_until '[[ -e $T/calls && "$(<$T/calls)" == *command* ]]'
  assert_content $T/calls $'immediate 1\ncommand'
  zpty -d session
}
