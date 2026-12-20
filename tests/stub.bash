write_stub() {
  local stub_path="$1"
  local body_path="${stub_path%/*}/.${stub_path##*/}.stub"
  cat > "$body_path"
  if [ -n "${STUB_DISPATCHER:-}" ]; then
    ln -sfn "$STUB_DISPATCHER" "$stub_path"
  else
    rm -f "$stub_path"
    cp "$body_path" "$stub_path"
    chmod +x "$stub_path"
  fi
}
