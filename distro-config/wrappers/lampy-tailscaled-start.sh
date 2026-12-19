#!/bin/bash
mkdir -p /run/tailscale /var/lib/tailscale
exec /usr/sbin/tailscaled --state=/var/lib/tailscale/tailscaled.state --socket=/run/tailscale/tailscaled.sock
