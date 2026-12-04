#!/bin/bash

# Issue #4016: with gNFS not built (default since 11), "nfs.disable" was
# unknown to glusterd. It got dropped from volinfo when the volume info file
# was restored/re-written, so the volume checksum of upgraded nodes differed
# from not-yet-upgraded ones and peers got rejected during rolling upgrades.
#
# The test checks that the key survives (a) volume create, (b) a glusterd
# restart with an "old" info file that carries the key and (c) a store
# rewrite, and that the volume checksum stays identical on both peers.
#
# Real mixed-version check (manual): run a 2 node cluster on 10.x, create a
# volume, upgrade one node to this build, restart it and verify
# "gluster peer status" shows both peers "Peer in Cluster (Connected)" and
# "gluster volume set <vol> <opt> <val>" issued on either node keeps both
# /var/lib/glusterd/vols/<vol>/cksum files identical.

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc
. $(dirname $0)/../../cluster.rc

function info_has_nfs_disable {
    grep -c "^nfs.disable=on$" $1/glusterd/vols/$V0/info
}

function vol_cksum {
    cat $1/glusterd/vols/$V0/cksum
}

function cksums_equal {
    [ "$(vol_cksum $B1)" == "$(vol_cksum $B2)" ] && echo Y || echo N
}

function gnfs_built {
    $CLI_1 volume set help 2>/dev/null | grep -q "^Option: nfs.enable-ino32" \
        && echo 1 || echo 0
}

function volume_get_field_1 {
    $CLI_1 volume get $1 $2 | tail -1 | awk '{print $2}'
}

cleanup;

TEST launch_cluster 2
TEST $CLI_1 peer probe $H2
EXPECT_WITHIN $PROBE_TIMEOUT 1 peer_count

TEST $CLI_1 volume create $V0 $H1:$B1/$V0 $H2:$B2/$V0
TEST $CLI_1 volume start $V0

# (a) nfs.disable=on must be persisted on both peers.
EXPECT "1" info_has_nfs_disable $B1
EXPECT "1" info_has_nfs_disable $B2
EXPECT "Y" cksums_equal
EXPECT "on" volume_get_field_1 $V0 nfs.disable

# (b) Restart glusterd on one node; key and checksum must be preserved and
# the peer must not be rejected.
TEST kill_glusterd 2
TEST start_glusterd 2
EXPECT_WITHIN $PROBE_TIMEOUT 1 peer_count
EXPECT "1" info_has_nfs_disable $B2
EXPECT "Y" cksums_equal

# (c) Force a rewrite of the info file from both nodes.
TEST $CLI_1 volume set $V0 performance.readdir-ahead off
EXPECT "1" info_has_nfs_disable $B1
EXPECT "1" info_has_nfs_disable $B2
EXPECT "Y" cksums_equal

TEST $CLI_2 volume set $V0 performance.read-ahead off
EXPECT "1" info_has_nfs_disable $B1
EXPECT "1" info_has_nfs_disable $B2
EXPECT "Y" cksums_equal

# Full restart of both nodes, still in sync and connected.
TEST kill_glusterd 1
TEST kill_glusterd 2
TEST start_glusterd 1
TEST start_glusterd 2
EXPECT_WITHIN $PROBE_TIMEOUT 1 peer_count
EXPECT "Y" cksums_equal

# Without gNFS, nfs.disable can not be turned off, but setting it "on" must
# keep working for existing automation.
if [ "$(gnfs_built)" == "0" ]; then
    TEST ! $CLI_1 volume set $V0 nfs.disable off
    TEST $CLI_1 volume set $V0 nfs.disable on
    EXPECT "Y" cksums_equal
fi

cleanup;
