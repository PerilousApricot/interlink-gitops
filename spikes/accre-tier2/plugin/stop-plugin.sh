#!/bin/bash
# Stop the interLink SLURM plugin (edge).
pkill -x interlink-plugi 2>/dev/null && echo "interlink-plugin stopped" || echo "interlink-plugin was not running"
