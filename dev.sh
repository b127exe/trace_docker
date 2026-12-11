#!/usr/bin/env bash
# trace dev environment helper — run from anywhere: ./dev.sh <command>
set -e
cd "$(dirname "$0")"
COMPOSE="docker compose -f .devcontainer/docker-compose.yml"
BENCH=/workspace/development/frappe-bench
SITE=trace.localhost

running() { docker exec devcontainer-frappe-1 pgrep -f "bench start" >/dev/null 2>&1; }

case "${1:-start}" in
  start)
    $COMPOSE up -d
    if running; then
      echo "bench already running"
    else
      docker exec -d devcontainer-frappe-1 bash -c "cd $BENCH && bench start > logs/bench-start.log 2>&1"
      sleep 3
    fi
    echo "✅ http://localhost:8000  (Administrator / admin)"
    ;;
  stop)
    $COMPOSE down
    echo "stopped (site data preserved)"
    ;;
  restart) "$0" stop; "$0" start ;;
  status) $COMPOSE ps ;;
  shell)
    docker exec -e TERM=xterm-256color -w /workspace/development -it devcontainer-frappe-1 bash
    ;;
  logs) docker exec devcontainer-frappe-1 tail -f $BENCH/logs/bench-start.log ;;
  build) docker exec devcontainer-frappe-1 bash -c "cd $BENCH && bench build" ;;
  migrate)
    docker exec devcontainer-frappe-1 bash -c "cd $BENCH && bench --site $SITE migrate && bench --site $SITE clear-cache"
    ;;
  *) echo "usage: ./dev.sh {start|stop|restart|status|shell|logs|build|migrate}"; exit 1 ;;
esac
