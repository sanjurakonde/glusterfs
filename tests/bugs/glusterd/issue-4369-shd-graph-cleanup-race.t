#!/bin/bash

# Issue #4369: glustershd crashed (use after free of a destroyed graph) while
# a volume graph was detached from the multiplexed shd process.
#
# client_notify_dispatch_uniq() woke up glusterfs_graph_cleanup() (by setting
# graph->used = 0) and released ctx->notify_lock *before* marking
# ctx->notifying, so the cleanup thread could fini/destroy the graph while
# the CHILD_DOWN notification was still walking it.
#
# The test repeatedly detaches/attaches volume graphs from the single shd
# process (volume stop/start, glusterd restarts as in
# mgmt-handshake-and-volume-sync-post-glusterd-restart.t) and checks that shd
# never crashes. The race is timing dependent: increase ITERATIONS to stress
# it more, e.g. "ITERATIONS=200 prove -v <this test>".

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc

ITERATIONS=${ITERATIONS:-15}
NVOLS=5
SCRIPT_TIMEOUT=$((ITERATIONS * 60 + 300))

function keep_shd_up {
    $CLI volume status ${V0}_keep shd 2>/dev/null | \
        awk '/Self-heal Daemon/{print $7}' | head -1
}

function shd_crash_count {
    cat $(gluster --print-logdir)/glustershd.log 2>/dev/null | \
        grep -c "signal received: 11\|signal received: 6"
}

cleanup;
TEST glusterd
TEST pidof glusterd

# Keep one volume always up so that the shd process stays alive across
# detaches of the others.
TEST $CLI volume create ${V0}_keep replica 3 $H0:$B0/keep{0,1,2}
TEST $CLI volume start ${V0}_keep
# Note: TEST/EXPECT can not be used inside loops (the plan is computed
# statically), hence the helper functions below.
function create_start_vols {
    for i in $(seq 1 $NVOLS); do
        $CLI volume create ${V0}_$i replica 3 $H0:$B0/${V0}_${i}_{0,1,2} \
            || return 1
        $CLI volume start ${V0}_$i || return 1
    done
}

function wait_keep_shd_up {
    local t=0
    while [ $t -lt $PROCESS_UP_TIMEOUT ]; do
        [ "$(keep_shd_up)" == "Y" ] && return 0
        sleep 1; t=$((t + 1))
    done
    return 1
}

function stress_graph_detach {
    for iter in $(seq 1 $ITERATIONS); do
        # Detach all graphs at the same time (concurrent CHILD_DOWN storms).
        for i in $(seq 1 $NVOLS); do
            $CLI volume stop ${V0}_$i >/dev/null 2>&1 &
        done
        wait

        # Bounce glusterd while graphs are going away; it re-sends the
        # shd volfiles on reconnect.
        if [ $((iter % 3)) -eq 0 ]; then
            pkill -x glusterd
            sleep 1
            glusterd
        fi
        wait_keep_shd_up || { echo "shd down at iteration $iter"; return 1; }

        for i in $(seq 1 $NVOLS); do
            $CLI volume start ${V0}_$i force >/dev/null 2>&1
        done
        wait_keep_shd_up || { echo "shd down at iteration $iter"; return 1; }
        [ "$(shd_crash_count)" == "0" ] || \
            { echo "shd crashed at iteration $iter"; return 1; }
    done
}

TEST create_start_vols
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "Y" keep_shd_up

TEST stress_graph_detach

# shd is still up and no crash was recorded in its log (glusterd restarts
# shd if it died, so the log is the reliable signal; also check for core
# files when running via run-tests.sh).
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "Y" keep_shd_up
EXPECT "0" shd_crash_count

cleanup;
