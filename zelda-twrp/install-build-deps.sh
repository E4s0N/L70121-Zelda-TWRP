#!/usr/bin/env bash
set -euo pipefail

project="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
proxy="${1:?Pass the proxy URL reachable from WSL}"
options=(
    -o "Dir::Etc::sourcelist=$project/debian-build.sources"
    -o Dir::Etc::sourceparts=-
    -o Acquire::Languages=none
    -o Acquire::Retries=1
    -o Acquire::https::Timeout=25
    -o "Acquire::https::Proxy=$proxy"
)

apt-get "${options[@]}" update
apt-get "${options[@]}" --yes --no-install-recommends install \
    ca-certificates git git-lfs curl python3 python-is-python3 build-essential \
    bc bison flex file gpg gpg-agent gperf zip unzip rsync cpio lz4 libxml2-utils \
    xsltproc libssl-dev zlib1g-dev libncurses-dev libelf-dev
