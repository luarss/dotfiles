setup_suite() {
  use_real_git_binary
  create_stub_dispatcher
}

use_real_git_binary() {
  [ "$(uname -s)" = Darwin ] || return 0
  [[ ":$PATH:" == *":/usr/bin:"* ]] || return 0
  local real_git
  real_git="$(xcrun --find git 2>/dev/null)" || return 0
  [ -x "$real_git" ] || return 0
  local developer_bin="${real_git%/git}"
  local wrapped_path=":$PATH:"
  wrapped_path="${wrapped_path/:\/usr\/bin:/:$developer_bin:/usr/bin:}"
  wrapped_path="${wrapped_path#:}"
  export PATH="${wrapped_path%:}"
}

create_stub_dispatcher() {
  local dispatcher_dir="$BATS_RUN_TMPDIR/stub-dispatcher"
  mkdir -p "$dispatcher_dir"
  export STUB_DISPATCHER="$dispatcher_dir/dispatch"
  printf '#!/bin/bash\nexec "$BASH" "${0%%/*}/.${0##*/}.stub" "$@"\n' > "$STUB_DISPATCHER"
  chmod +x "$STUB_DISPATCHER"
  : > "$dispatcher_dir/.dispatch.stub"
  "$STUB_DISPATCHER"
}
