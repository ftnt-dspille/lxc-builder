#!/bin/sh
# Combined build-time provision: Docker Engine + fuse-overlayfs (from
# install-docker.sh) AND ansible-core + fortinet.* collections (from
# install-ansible-fortinet.sh), inlined (not sourced -- the build chroot
# only gets this one file copied in, see build-lxc.sh "provision script").
# Keep in sync with both source scripts if either changes.
set -eu

echo "=== [1/2] install-docker ==="
# install-docker.sh -- provision script for LXC image build.
# Installs Docker CE on RHEL-family (Rocky/Alma/CentOS 9) inside the build chroot.

echo "[install-docker] detecting package manager ..."
if command -v dnf >/dev/null 2>&1; then
    PKG_MGR=dnf
elif command -v yum >/dev/null 2>&1; then
    PKG_MGR=yum
else
    echo "[install-docker] ERROR: no dnf/yum found" >&2
    exit 1
fi

echo "[install-docker] installing dnf-plugins-core ..."
$PKG_MGR install -y -q dnf-plugins-core

echo "[install-docker] adding docker-ce repo ..."
$PKG_MGR config-manager -y --add-repo https://download.docker.com/linux/centos/docker-ce.repo

# The docker-ce.repo uses $releasever in its URLs. After the Rocky minor-pin
# (distro-sync --releasever 9.7) that resolves to "9.7", but download.docker.com
# only publishes by MAJOR (/linux/centos/9/...). Left as-is the repodata 404s:
#   "Cannot download repodata/repomd.xml: All mirrors were tried"
# Pin the repo's releasever to the EL major so the URLs resolve.
MAJOR="$(. /etc/os-release 2>/dev/null; echo "${VERSION_ID%%.*}")"
[ -n "$MAJOR" ] || MAJOR=9
echo "[install-docker] pinning docker-ce repo to EL major $MAJOR ..."
sed -i "s/\$releasever/${MAJOR}/g" /etc/yum.repos.d/docker-ce.repo
# gpgcheck stays on: docker-ce.repo ships gpgcheck=1 + gpgkey on download.docker.com
# and that host is reachable here (the .repo file itself downloads fine). The only
# failure was the wrong $releasever path, fixed above -- don't weaken verification.

echo "[install-docker] installing docker-ce ..."
$PKG_MGR install -y -q \
    docker-ce \
    docker-ce-cli \
    containerd.io \
    docker-compose-plugin \
    docker-buildx-plugin

echo "[install-docker] enabling docker.service ..."
systemctl enable docker.service 2>/dev/null || true

# Docker-in-LXC: overlayfs/overlay2 can't handle whiteout files inside an LXC
# container (kernel limitation). Force the vfs storage driver so image layers
# extract cleanly. Without this, pulling/loading images fails with:
#   "failed to convert whiteout file ...: operation not supported"
mkdir -p /etc/docker
echo '{"storage-driver":"vfs"}' > /etc/docker/daemon.json

DOCKER_VERSION=$(docker --version 2>/dev/null || echo "unknown")
echo "[install-docker] baked: $DOCKER_VERSION"

echo "=== [2/2] install-ansible-fortinet (RHEL/dnf, not the apt-get original) ==="
# Baked into the image at BUILD time (lxc-builder's --provision-script hook,
# runs in-chroot with network access). Gives devices/fmgfaz_onboard (in
# fabric_studio_terraform) a base image where run-onboard.sh's fast-path check
# (ansible-playbook + the fortinet.* collections already present) is true from
# first boot -- no dnf/ansible-galaxy install at fabric-launch time.
#
# install-ansible-fortinet.sh (this repo's own copy) is apt-get/Debian --
# written for fmgfaz_onboard's other, Debian-based deployments. This base is
# Rocky/dnf, so this phase is a from-scratch RHEL port, not an inline of that
# script. ansible-core is normally EPEL on RHEL9/Rocky9, but epel-release
# isn't resolvable from these vault-pinned (9.7-exact) repos -- pip instead
# (ansible-core is a real PyPI package), avoiding EPEL entirely. python3-pip/
# git/nmap-ncat ARE in Rocky's base AppStream, no EPEL needed for those.
dnf install -y -q python3-pip git nmap-ncat
python3 -m pip install --no-cache-dir --upgrade pip
python3 -m pip install --no-cache-dir ansible-core requests

ansible-galaxy collection install \
    fortinet.fortios \
    fortinet.fortimanager \
    fortinet.fortianalyzer

ansible --version | head -1
echo "install-ansible-fortinet (rhel): done"

echo "install-docker-ansible: done"
