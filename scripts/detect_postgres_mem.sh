#!/usr/bin/env bash
set -euo pipefail

# Computes an adaptive PostgreSQL container memory limit based on host RAM.
# Allocates ~25% of total host memory, clamped to [1g, 32g].
compute_postgres_mem_limit() {
  local mem_kb total_gb limit_gb
  if [[ -r /proc/meminfo ]]; then
    mem_kb=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
    total_gb=$(( (mem_kb + 1048575) / 1048576 ))
  else
    total_gb=4
  fi

  limit_gb=$(( total_gb / 4 ))
  if (( limit_gb < 1 )); then
    limit_gb=1
  elif (( limit_gb > 32 )); then
    limit_gb=32
  fi

  echo "${limit_gb}g"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  compute_postgres_mem_limit
fi
