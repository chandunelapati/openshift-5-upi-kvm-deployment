#!/bin/bash
# Returns 1 if haproxy is NOT active
if ! systemctl is-active --quiet haproxy; then
    exit 1
fi
exit 0
