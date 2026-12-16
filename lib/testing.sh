#!/usr/bin/env bash

testing_unit() {
  bash "$FW_SOURCE_ROOT/tests/unit.sh"
}

testing_integration() {
  fw_require_root
  bash "$FW_SOURCE_ROOT/tests/integration.sh"
}

testing_static() {
  fw_require_cmd bash
  local file
  for file in "$FW_SOURCE_ROOT"/bin/firewall-pro "$FW_SOURCE_ROOT"/lib/*.sh "$FW_SOURCE_ROOT"/tests/*.sh "$FW_SOURCE_ROOT"/firewall-pro.sh "$FW_SOURCE_ROOT"/firewall-menu.sh; do
    [[ -f $file ]] || continue
    bash -n "$file" || return 1
  done
  if command -v shellcheck >/dev/null 2>&1; then
    shellcheck --severity=error "$FW_SOURCE_ROOT"/bin/firewall-pro "$FW_SOURCE_ROOT"/lib/*.sh "$FW_SOURCE_ROOT"/tests/*.sh "$FW_SOURCE_ROOT"/firewall-pro.sh "$FW_SOURCE_ROOT"/firewall-menu.sh
  else
    fw_warn "ShellCheck não instalado; somente bash -n foi executado."
  fi
}

testing_all() {
  testing_static
  testing_unit
  if [[ ${1:-} == "--integration" ]]; then
    testing_integration
  fi
}
