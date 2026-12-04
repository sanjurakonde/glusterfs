#!/bin/bash

# Issue #4380: glusterd must start (and start glustershd) even when the
# geo-replication binary (gsyncd) is not installed.

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc
. $(dirname $0)/../../env.rc

GSYNCD=$GLUSTER_LIBEXECDIR/gsyncd
GSYNCD_BAK=$GSYNCD.issue4380.bak

function restore_gsyncd {
    [ -e $GSYNCD_BAK ] && mv -f $GSYNCD_BAK $GSYNCD
}
trap restore_gsyncd EXIT

cleanup;

# On older glibc (e.g. 2.28 on EL8, where this was reported) posix_spawnp()
# returns success for a missing binary and the child exits with 127, so
# glusterd read EOF from "gsyncd --version", treated geo-rep as "not working"
# and failed init. Newer glibc returns ENOENT instead, which hides the bug,
# so emulate the old behaviour with an LD_PRELOAD shim.
SHIM=$(dirname $0)/issue-4380-old-glibc-spawn
TEST build_tester $(dirname $0)/issue-4380-old-glibc-spawn.c -shared -fPIC -ldl
TEST test -f $SHIM

TEST glusterd
TEST pidof glusterd

TEST $CLI volume create $V0 replica 3 $H0:$B0/${V0}{0,1,2}
TEST $CLI volume start $V0
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "Y" glustershd_up_status

# Make gsyncd "not installed".
TEST mv $GSYNCD $GSYNCD_BAK
TEST ! test -e $GSYNCD

# Restart glusterd (and shd) without gsyncd.
TEST killall_gluster
TEST LD_PRELOAD=$(readlink -f $SHIM) glusterd
TEST pidof glusterd

# glusterd must have completed init: volume is visible and shd is running.
EXPECT "Started" volinfo_field $V0 'Status'
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "Y" glustershd_up_status
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "1" shd_count

# The geo-rep module must have been reported as "not installed", not as
# "not working".
EXPECT "0" echo $(grep -c "geo-replication module not working as desired" \
                  $(gluster --print-logdir)/glusterd.log)

TEST restore_gsyncd
TEST rm -f $SHIM
cleanup;
