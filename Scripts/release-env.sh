# SPDX-License-Identifier: MIT
# shellcheck shell=bash
# Sourced by GCP/publish scripts. The only place these names are defined.
export MTATS_GCP_PROJECT=mtats-release
export MTATS_BUCKET=mtats-releases
export MTATS_GITHUB_REPO=marvinmarnold/mtats
# The one version that is also published to the old beta feed, beta/appcast.xml, untagged and as that
# file's last item: installs from before update channels read only that file. It is written here and
# nowhere else. If this candidate fails, its fix moves this to the next one. The environment may set
# it, which only the release rehearsal and the shell tests do.
export MTATS_LAST_OLD_BETA_VERSION="${MTATS_LAST_OLD_BETA_VERSION:-0.1.5-rc.2}"
