#!/usr/bin/env bash

# The atuin server runs on the NAS. Point the client at the loopback-only
# publish so sync traffic stays off the Traefik published-port path
# (agent-friction#126). Other machines keep the public URL in the config
# file, which the theme renderer owns.
export ATUIN_SYNC_ADDRESS="http://127.0.0.1:38097"
