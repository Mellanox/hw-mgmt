#!/bin/bash
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2021-2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause

hw_management_path=/var/run/hw-management
environment_path=$hw_management_path/environment
alarm_path=$hw_management_path/alarm
eeprom_path=$hw_management_path/eeprom
led_path=$hw_management_path/led
system_path=$hw_management_path/system
watchdog_path=$hw_management_path/watchdog
config_path=$hw_management_path/config
events_path=$hw_management_path/events
thermal_path=$hw_management_path/thermal
jtag_path=$hw_management_path/jtag
power_path=$hw_management_path/power
fw_path=$hw_management_path/firmware
bin_path=$hw_management_path/bin
dynamic_boards_path=$config_path/dynamic_boards
udev_ready=$hw_management_path/.udev_ready
LOCKFILE="/var/run/hw-management-chassis.lock"
if [ -d /sys/devices/virtual/dmi/id ]; then
	board_type_file=/sys/devices/virtual/dmi/id/board_name
	sku_file=/sys/devices/virtual/dmi/id/product_sku
	system_ver_file=/sys/devices/virtual/dmi/id/product_version
else
	board_type_file=/var/run/hw-management/config/pn
	sku_file=/var/run/hw-management/config/hid
	system_ver_file=/var/run/hw-management/config/bom
fi
pn_file=/sys/devices/virtual/dmi/id/product_name
devtree_file=$config_path/devtree
dpu2host_events_file=$config_path/dpu_to_host_events
dpu_events_file=$config_path/dpu_events
power_events_file=$config_path/power_events
i2c_bus_def_off_eeprom_cpu_file=$config_path/i2c_bus_def_off_eeprom_cpu
i2c_comex_mon_bus_default_file=$config_path/i2c_comex_mon_bus_default
l1_switch_health_events=("intrusion" "pwm_pg" "thermal1_pdb" "thermal2_pdb")
smart_switch_dpu2host_events=("dpu1_ready" "dpu2_ready" "dpu3_ready" "dpu4_ready" \
			      "dpu1_shtdn_ready" "dpu2_shtdn_ready" \
			      "dpu3_shtdn_ready" "dpu4_shtdn_ready")
smart_switch_dpu_events=("pg_1v8" "pg_dvdd" "pg_vdd pg_vddio" "thermal_trip" \
			 "ufm_upgrade_done" "vdd_cpu_hot_alert" "vddq_hot_alert" \
			 "pg_comparator" "pg_hvdd pg_vdd_cpu" "pg_vddq" \
			 "vdd_cpu_alert" "vddq_alert")
# Power events reported through the CPLD cpu_shutdown_req bit. The BMC sets
# that bit both from its front panel power button interrupt handler and on a
# GracefulPwrOff Redfish command, so both are reported as a single
# graceful_pwr_off event.
cpld_power_events=("graceful_pwr_off")
ui_tree_sku=`cat $sku_file`
ui_tree_archive=
udev_event_log="/var/log/udev_events.log"
udev_event_log_max_size=4194304
vm_sku=`cat $sku_file`
vm_vpd_path="/etc/hw-management-virtual/$vm_sku"
cpldreg_log_file=/var/log/hw-mgmt-cpldreg.log
fixup_hook_script=/usr/local/bin/hw-management-fixup.sh
asic_chipup_status=/run/.asic_chipup_completed
# TC run state across hw-management stop/start. Outside $hw_management_path
# (removed on stop). Keep in sync with hw-management-tc.service.
tc_state_file="/var/run/.hw-management-tc-state"
# Set by hw-management-start-post.sh for a SKU whose label tree is built at run
# time instead of extracted from a ui_tree archive. Tells
# hw-management-sysfs-monitor.sh to publish config/labels_ready once the tree
# has settled. Outside $hw_management_path (removed on stop).
labels_pending_file="/var/run/.hw-management-labels-pending"
labels_maker_script="hw-management-labels-maker.sh"
# Cap on the drain of the makers still in flight when the tree settles.
labels_maker_timeout=30

declare -A psu_fandir_vs_pn=(["00KX1W"]=R ["00MP582"]=F ["00MP592"]=R ["00WT061"]=F \
["00WT062"]=R ["00WT199"]=F ["01FT674"]=F ["01FT691"]=F ["01LL976"]=F \
["01PG798"]=F ["01PG800"]=R ["02YF120"]=R ["02YF121"]=F ["03GX980"]=F \
["03GX981"]=R ["03KH192"]=F ["03KH193"]=R ["03KH194"]=F ["03KH195"]=R \
["03LE223"]=F ["03LE224"]=R ["071-000-203-01"]=F ["071-000-588"]=F ["07XY0Y"]=F \
["08WP7W"]=F ["0YX5GR"]=R ["105-575-071-00"]=F ["105-575-072-00"]=F \
["105-575-074-00"]=F ["304643"]=R ["322285"]=R ["326013"]=R ["326146"]=R \
["326329"]=R ["675170-001"]=F ["675171-001"]=R ["841985-001"]=F \
["841986-001"]=R ["90Y3770"]=F ["90Y3780"]=R ["90Y3800"]=F ["90Y3802"]=R \
["930-9SPSU-00RA-00A"]=R ["930-9SPSU-00RA-00B"]=R ["9802A00E"]=R \
["98Y6356"]=F ["98Y6357"]=F ["MGA100-PS"]=F ["MSX60-PF"]=F ["MSX60-PR"]=R \
["MTDF-PS-A"]=F ["MTDF-PS-B"]=F ["MUA90-PF"]=F ["MUA96-PF"]=R ["P10613-001"]=F \
["PSU-AC-150-B"]=F ["PSU-AC-150-F"]=R ["PSU-AC-150W-B"]=F ["PSU-AC-150W-F"]=R \
["PSU-AC-400-B"]=F ["PSU-AC-400-F"]=R ["PSU-AC-650A-B"]=F ["PSU-AC-650A-F"]=R \
["PSU-AC-850A-B"]=F ["PSU-AC-850A-F"]=R ["PSU-AC-920-F"]=R ["PSU-AC-920W-F"]=R \
["YM-1151D-A02R"]=F ["YM-1151D-A03R"]=R ["YM-1921A-A01R"]=R ["SP57B0808724"]=R \
["675172-001"]=F ["675173-001"]=R ["687089-001"]=F ["687090-001"]=F \
["687091-001"]=F ["688790-001"]=F ["688791-001"]=F ["841987-001"]=F \
["841988-001"]=R ["P10612-001"]=F ["P10613-001"]=F \
["00MP581"]=F ["00MP583"]=F ["00MP591"]=R ["00MP593"]=R ["SP57A44110"]=F \
["SF17A44112"]=F ["SP57A44111"]=R ["SF17A44113"]=R ["SP57A80805"]=R \
["SP57A80806"]=F ["SF17B06515"]=F ["SF17B06516"]=R ["SP57B06517"]=F \
["SP57B06518"]=R ["SF17B08721"]=R ["SF17B08722"]=F ["SP57B08723"]=F \
["SP57B08724"]=R ["SP57B08725"]=F ["SP57B08726"]=R ["SF17B27987"]=F \
["SF17B27988"]=R ["SP57B42423"]=F ["SP57B42424"]=R ["90Y3769"]=F ["90Y3771"]=F \
["90Y3779"]=R ["90Y3781"]=R ["90Y3779"]=R ["SA001871"]=F ["00WT021"]=F \
["105-575-014-00"]=F )

declare -A psu_type_vs_eeprom=( ["FSP016-9G0G"]="24c02" ["FSP017-9G0G"]="24c02" )

declare -A sys_fandir_vs_pn=(["00MP584"]=F ["00MP594"]=R ["00MP593"]=R \
["841987-001"]=F ["841988-001"]=R  )

base_cpu_bus_offset=10
max_tachos=20
fan_debounce_timeout_ms=750
fan_debounce_poll_ms=50
fan_dir_lock_file="/var/run/hw-management-fan-dir.lock"
i2c_asic_bus_default=2
i2c_asic2_bus_default=3
i2c_bus_min=1
i2c_bus_max=26
bmc_i2c_bus_max=9
bmc_i2c_bus_offset=70
cpu_type=

# CPU Family + CPU Model should identify exact CPU architecture
# IVB - Ivy-Bridge
# RNG - Atom Rangeley
# BDW - Broadwell-DE
# CFL - Coffee Lake
# DNV - Denverton
# BF3 - BlueField-3
# AMD_SNW - AMD Snow Owl - EPYC Embedded 3000
# AMD_V3000 - AMD V3000
# AMD_FRNG - AMD FireRange
# ARMv7 - Aspeed 2600
IVB_CPU=0x63A
RNG_CPU=0x64D
BDW_CPU=0x656
CFL_CPU=0x69E
DNV_CPU=0x65F
BF3_CPU=0xD42
AMD_SNW_CPU=0x171
AMD_V3000_CPU=0x1944
AMD_FRNG_CPU=0x1A44
ARMv7_CPU=0xC07
amd_snw_i2c_sodimm_dev=/sys/devices/platform/AMDI0010:02
n5110_mctp_bus="0"
n5110_mctp_addr="1040"


# Optional per-LED-type control map, saved as space-separated pairs in
# $config_path/led_control_type: "name type [name type ...]".
# Name may be exact (fan, led_status) or a glob mask (fan*, led_psu?).
# Example in *_specific(): led_control_type=(status "$LED_CONTROL_HW" "fan*" "$LED_CONTROL_SW")
# Quote masks ("fan*", "led?") so the shell does not expand them.
# Unset map or missing LED name uses LED_CONTROL_HW_SW.

# LED control owner. Written to led/led_<name>_control.
# Platform *_specific() may set led_control_type=(name type ...) pairs.
LED_CONTROL_SW="led_sw"
LED_CONTROL_HW="led_hw"
LED_CONTROL_HW_SW="led_hw_sw"

# hw-mngmt-sysfs-monitor GLOBALS
SYSFS_MONITOR_TIMEOUT=20 # Total Sysfs T/O.
SYSFS_MONITOR_DELAY=1 # Internal delay for Sysfs monitor loop to free CPU.
SYSFS_MONITOR_RDY_FILE=$hw_management_path/sysfs_labels_rdy
SYSFS_MONITOR_RESET_FILE_A="/tmp/sysfs_monitor_time_a"
SYSFS_MONITOR_RESET_FILE_B="/tmp/sysfs_monitor_time_b"
SYSFS_MONITOR_PID_FILE="/tmp/sysfs_monitor.pid"

# hw-mngmt-fast-sysfs-monitor GLOBALS
FAST_SYSFS_MONITOR_INTERVAL=1  # 1 seconds
FAST_SYSFS_MONITOR_TIMEOUT=300   # 5 minutes
FAST_SYSFS_MONITOR_LABELS_JSON="/etc/hw-management-fast-sysfs-monitor/fast_sysfs_labels.json"
FAST_SYSFS_MONITOR_PID_FILE="/tmp/fast_sysfs_monitor.pid"
FAST_SYSFS_MONITOR_RDY_FILE=$hw_management_path/fast_sysfs_labels_rdy

# Switch mlxsw asic ready flag file. Indication for module/asic/fan/pwm ready on SPC1 systems
# applicable only for SPC1 systems.
SYSFS_MONITOR_MLXSW_RDY_FILE=$hw_management_path/sysfs_mlxsw_rdy

log_err()
{
    logger -t hw-management -p daemon.err "$@"
}

log_info()
{
    logger -t hw-management -p daemon.info "$@"
}

# Send stdout/stderr of the calling script to syslog (tag hw-management) only, so each
# line is recorded once. The journal gets the same lines through logger, under the same
# tag. Applied only when running as a systemd unit (INVOCATION_ID is set); manual runs
# keep the terminal output. Call from the main script body, as exec redirection applies
# to the whole process. Only the first caller redirects: a child script started from a
# redirected parent writes to the parent's pipe, which already reaches syslog. The flag
# is exported so the children and the Python helpers skip the redirect as well.
log_redirect_std_to_syslog()
{
    [ -n "$INVOCATION_ID" ] || return 0
    [ -z "$HW_MGMT_STD_REDIRECTED" ] || return 0
    export HW_MGMT_STD_REDIRECTED=1
    exec > >(logger -t hw-management -p daemon.info) \
         2> >(logger -t hw-management -p daemon.err)
}

trace_udev_events()
{
	log_size=$(stat -c %s "$udev_event_log" 2>/dev/null || echo 0)
	if [ "$log_size" -ge "$udev_event_log_max_size" ]; then
		if ! pgrep -x logrotate > /dev/null 2>&1; then
			/usr/sbin/logrotate --state /var/lib/logrotate/status /etc/logrotate.d/udev 2>/dev/null
		fi
	fi
	echo "[$(date '+%Y-%m-%d %H:%M:%S.%3N')] $@" >> $udev_event_log
	return 0
}

show_hw_info()
{
	arch=$(uname -m)
	if [ "$arch" = "aarch64" ]; then
		CPLD_IOREG_RANGE=512
	else
		CPLD_IOREG_RANGE=256
	fi

	# 1. Get the cpldreg dump
	io_dump=$(iorw -b 0x2500 -r -l  $CPLD_IOREG_RANGE | expand)

	# 2. Add extra reg dump [0x203d, 0x20f4] x86 only
	if [ "$arch" = "x86_64" ]; then
		extra_dump1=$(iorw -b 0x203d -r -l 1 | expand)
		extra_dump2=$(iorw -b 0x20f4 -r -l 1 | expand)
		io_dump="$io_dump"$'\n'"$extra_dump1"$'\n'"$extra_dump2"
	fi

	log_info "== cpld reg dump start =="
    echo "$io_dump" | logger
	log_info "== cpld reg dump end =="

	# 1. Append the new cpldreg dump entry
 	timestamp=$(date +"%d_%m_%y %H:%M:%S")
	echo "====== $timestamp cpldreg dump ======" >> "$cpldreg_log_file"
	echo "$io_dump" >> "$cpldreg_log_file"
	echo "================================" >> "$cpldreg_log_file"
	echo "" >> "$cpldreg_log_file"

	N_REC=100
	MSG_LINES=$(echo "$io_dump" | wc -l)
	dump_max_lines=$(($N_REC * ($CPLD_IOREG_RANGE / $MSG_LINES + 4)))
	tail -n $dump_max_lines "$cpldreg_log_file" > "${cpldreg_log_file}.tmp" && mv "${cpldreg_log_file}.tmp" "$cpldreg_log_file"
}

check_cpu_type()
{
	if [ ! -f $config_path/cpu_type ]; then
		mkdir -p $config_path
		# ARM CPU provide "CPU part" field, x86 does not. Check for ARM first.
		cpu_pn=$(grep -m1 "CPU part" /proc/cpuinfo | awk '{print $4}')
		cpu_pn=`echo $cpu_pn | cut -c 3- | tr a-z A-Z`
		cpu_pn=0x$cpu_pn
		if [ "$cpu_pn" == "$BF3_CPU" ] || [ "$cpu_pn" == "$ARMv7_CPU" ]; then
			cpu_type=$cpu_pn
			echo $cpu_type > $config_path/cpu_type
			print_function_call "$0" "${FUNCNAME[0]}" "cpu_type:$cpu_type"
			return 0
		fi

		family_num=$(grep -m1 "cpu family" /proc/cpuinfo | awk '{print $4}')
		model_num=$(grep -m1 model /proc/cpuinfo | awk '{print $3}')
		cpu_type=$(printf "0x%X%X" "$family_num" "$model_num")
		echo $cpu_type > $config_path/cpu_type
	else
		cpu_type=$(cat $config_path/cpu_type)
	fi
	print_function_call "$0" "${FUNCNAME[0]}" "cpu_type:$cpu_type"
}

find_i2c_bus()
{
    # Find physical bus number of Nvidia I2C controller. The default
    # number is 1, but it could be assigned to others id numbers on
    # systems with different CPU types.
    if [ -f $config_path/i2c_bus_offset ]; then
        i2c_bus_offset=$(< $config_path/i2c_bus_offset)
        return
    fi

	case "$ui_tree_sku" in
	VMOD0021)
		bus_min=$bmc_i2c_bus_min
		bus_max=$bmc_i2c_bus_max
		;;
	*)
		bus_min=$i2c_bus_min
		bus_max=$i2c_bus_max
		;;
	esac

    for ((i="$bus_min"; i<"$bus_max"; i++)); do
        folder=/sys/bus/i2c/devices/i2c-$i
        if [ -d $folder ]; then
            name=$(cut $folder/name -d' ' -f 1)
            if [ "$name" == "i2c-mlxcpld" ]; then
                i2c_bus_offset=$((i-1))
                case $sku in
                    HI151|HI156)
                        i2c_bus_offset=$((i2c_bus_offset-1))
                    ;;
                    default)
                    ;;
                esac

                echo $i2c_bus_offset > $config_path/i2c_bus_offset
                print_function_call "$0" "${FUNCNAME[0]}" \
			"i2c_bus_offset:$i2c_bus_offset sku:$sku"
                return
            fi
        fi
    done

    # udev "remove" events can arrive after hw-management stop has already
    # deleted the I2C devices and removed $hw_management_path (including the
    # "stopping" flag). In that case the missing infrastructure is expected,
    # not an error - only trace it.
    if [ ! -d "$config_path" ]; then
        print_function_call "$0" "${FUNCNAME[0]}" \
	    "hw-management is not running, skip bus_min:$bus_min bus_max:$bus_max"
        exit 0
    fi

    log_err "I2C infrastructure is not created"
    print_function_call "$0" "${FUNCNAME[0]}" \
	"I2C infrastructure is not created bus_min:$bus_min bus_max:$bus_max"
    exit 0
}

lock_service_state_change()
{
    exec {LOCKFD}>${LOCKFILE}
    /usr/bin/flock -x ${LOCKFD}
    trap "/usr/bin/flock -u ${LOCKFD}" EXIT SIGINT SIGQUIT SIGTERM
}

unlock_service_state_change()
{
    /usr/bin/flock -u ${LOCKFD}
}

# This function checks if the labels are enabled for the current platform.
# Returns 0 if labels are enabled, 1 otherwise.
check_labels_enabled()
{
    if [ "$ui_tree_sku" = "HI130" ] ||
        [ "$ui_tree_sku" = "HI151" ] ||
        [ "$ui_tree_sku" = "HI157" ] ||
        [ "$ui_tree_sku" = "HI158" ] ||
        [ "$ui_tree_sku" = "HI162" ] ||
        [ "$ui_tree_sku" = "HI166" ] ||
        [ "$ui_tree_sku" = "HI167" ] ||
        [ "$ui_tree_sku" = "HI169" ] ||
        [ "$ui_tree_sku" = "HI170" ] || 
        [ "$ui_tree_sku" = "HI173" ] ||
        [ "$ui_tree_sku" = "HI175" ] ||
        [ "$ui_tree_sku" = "HI176" ] ||
        [ "$ui_tree_sku" = "HI177" ] ||
        [ "$ui_tree_sku" = "HI178" ] ||
        [ "$ui_tree_sku" = "HI179" ] ||
        [ "$ui_tree_sku" = "HI180" ] ||
        [ "$ui_tree_sku" = "HI194" ]; then
        ui_tree_archive_file="$(get_ui_tree_archive_file)"
        if [ ! -e "$ui_tree_archive_file" ]; then
            return 0
        fi
    fi
    return 1
}

# Wait for the hw-management-labels-maker.sh instances spawned by check_n_link
# to finish. Returns 1 if any of them is still running after the timeout.
wait_labels_maker_done()
{
    local waited=0

    while pgrep -f "$labels_maker_script" > /dev/null 2>&1; do
        if [ "$waited" -ge "$labels_maker_timeout" ]; then
            return 1
        fi
        sleep 1
        waited=$((waited + 1))
    done
    return 0
}

# Publish config/labels_ready for a SKU whose label tree is built at run time.
# Called from hw-management-sysfs-monitor.sh once the tree has settled: a maker
# is spawned from check_n_link, which is also what refreshes the monitor
# timestamps, so by then every maker has been spawned and only the ones still
# in flight have to be drained. No-op when hw-management-start-post.sh
# extracted a ui_tree archive and published the indicator itself.
publish_labels_ready()
{
    [ -f "$labels_pending_file" ] || return 0

    if ! wait_labels_maker_done; then
        log_err "Label tree is still being built after ${labels_maker_timeout}s"
    fi
    rm -f "$labels_pending_file"
    echo 1 > "$config_path"/labels_ready
    log_info "Labels data base is ready"
}

# This function checks if the platform is having BSP emulation support.
# return 0 if supported, 1 otherwise.
check_if_simx_supported_platform()
{
	case $vm_sku in
		HI130|HI122|HI144|HI147|HI157|HI112|MSN2700-CS2FO|MSN2410-CB2F|MSN2100|\
		HI160|HI158|HI166|HI171|HI172|HI173|HI174|HI176|HI179|HI180|HI181|HI183|\
		HI186|HI187|HI193|HI194|HI199|HI200|HI201|HI203|HI195)
			return 0
			;;

		*)
			return 1
			;;
	esac
}

# It also checks if the environment is SimX.
check_simx()
{
	if [ -n "$(lspci -vvv | grep SimX)" ]; then
		return 0
	else
		return 1
	fi
}

# This function checks if ThermalControl supports current platform
# Returns 1 if TC is supported, 0 otherwise.
check_tc_is_supported()
{
	if grep -q '"platform_support" : 0' $config_path/tc_config.json; then
		return 0
	else
		return 1
	fi
}

# Read once and remove. Prints "started" or nothing if missing/invalid.
consume_tc_saved_state()
{
	local state=""

	if [ -L "$tc_state_file" ]; then
		rm -f "$tc_state_file"
		return
	fi
	if [ ! -f "$tc_state_file" ]; then
		return
	fi
	state=$(tr -d '[:space:]' < "$tc_state_file" 2>/dev/null)
	rm -f "$tc_state_file"
	case $state in
		started)
			print_function_call "$0" "${FUNCNAME[0]}" "state:started"
			printf '%s\n' "$state"
			;;
	esac
}

# This function checks if BMC is supported for current platform
# Returns 0 if BMC is supported, 1 otherwise.
check_bmc_is_supported()
{
	case $vm_sku in
		HI166|HI167|HI169|HI170|HI176|HI177|HI180|HI183|HI187|HI188|HI193|HI194|HI195)
			return 0
			;;

		*)
			return 1
			;;
	esac
}

# Returns 0 if is_redfish_disabled is True, 1 otherwise.
check_host_os_is_redfish_disabled()
{
	print_function_call "$0" "${FUNCNAME[0]}" "Checking host OS Redfish disabled started"
	local result=$(/usr/bin/hw_management_feature.py --get is_redfish_disabled)
	print_function_call "$0" "${FUNCNAME[0]}" "Checking host OS Redfish disabled result: $result"
	if [ "$result" == "True" ]; then
		return 0
	else
		return 1
	fi
}

# Returns 0 if is_usb0_managed_by_nos is True and a usb0 contract file exists.
check_host_usb0_managed_by_nos()
{
	print_function_call "$0" "${FUNCNAME[0]}" "Checking host USB0 managed by NOS started"
	local result
	result=$(/usr/bin/hw_management_feature.py --get is_usb0_managed_by_nos)
	print_function_call "$0" "${FUNCNAME[0]}" "Checking host USB0 managed by NOS result: $result"
	if [ "$result" != "True" ]; then
		return 1
	fi
	[ -f /etc/bmc-network-sonic.conf ] || [ -f /etc/bmc-usb-network.conf ]
}

# hw-management-sysfs-monitor.service owns the sysfs ready file, the hw-mgmt
# tree dump, the post fixup hook, the i2c trace teardown and config/labels_ready.
# systemd pulls it in after hw-management.service, but "hw-management.sh restart"
# and a manual start run do_start on their own, outside any systemd job, so
# nothing re-runs the monitor and the labels handoff never completes. Start it
# from here in that case. Only while hw-management.service is already active:
# during its ExecStart the unit reads "activating" and systemd starts the
# monitor itself, and when the unit is inactive the monitor Requires= would drag
# it in. --no-block because the monitor ExecStart returns only once the tree has
# settled.
start_sysfs_monitor_if_needed()
{
    print_function_call "$0" "${FUNCNAME[0]}" "entering..."
    [ "$(systemctl is-active hw-management.service 2>/dev/null)" = "active" ] || return 0
    systemctl is-active --quiet hw-management-sysfs-monitor.service 2>/dev/null && return 0

    log_info "Starting sysfs monitor to complete hw-management initialization"
    systemctl start --no-block hw-management-sysfs-monitor.service 2>/dev/null
}

# hw-management-bmc-login.service logs in to the BMC over Redfish, which also
# provisions the NOS account there. systemd pulls it in after
# hw-management.service, so the same reasoning as for the sysfs monitor above
# applies: a "hw-management.sh restart" or a manual start runs do_start outside
# any systemd job, and nothing would log in then.
#
# Unlike the monitor, this is not restricted to an active hw-management.service.
# A start after "systemctl stop hw-management.service" initializes the hardware
# while leaving that unit inactive, and the login has to happen on that path as
# well; the login unit has no Requires= on it, so starting it there initializes
# nothing a second time. --no-block because during the ExecStart of
# hw-management.service the login is ordered after the very unit we are running
# under, so a blocking start would wait for its own caller.
#
# The login unit remains active once its script has exited, so it is left alone
# only while the script is still running, and restarted otherwise: a start would
# do nothing to a unit that remains active after an earlier login.
start_bmc_login_if_needed()
{
    print_function_call "$0" "${FUNCNAME[0]}" "entering..."
    check_bmc_is_supported || return 0
    [ "$(systemctl show --property=SubState --value hw-management-bmc-login.service 2>/dev/null)" = "running" ] && return 0

    log_info "Starting BMC Redfish login"
    systemctl restart --no-block hw-management-bmc-login.service 2>/dev/null
}

# This function create or cleans sysfs monitor helper files.
init_sysfs_monitor_timestamp_files()
{
    print_function_call "$0" "${FUNCNAME[0]}" "entering..."
    SYSFS_MONITOR_FILES=(
        "$SYSFS_MONITOR_RESET_FILE_A"
        "$SYSFS_MONITOR_RESET_FILE_B"
    )

    # Remove all sysfs monitor files if they exist from previous runs.
    # They might contain garbage. Then create new ones.
    for FILE in "${SYSFS_MONITOR_FILES[@]}"; do
        [ -f "$FILE" ] && rm "$FILE"
        touch "$FILE"
    done

    # remove the sysfs ready file if it exists.
    if [[ -f "$SYSFS_MONITOR_RDY_FILE" ]]; then
        rm "$SYSFS_MONITOR_RDY_FILE"
    fi

    # remove the fast sysfs ready file if it exists.
    if [[ -f "$FAST_SYSFS_MONITOR_RDY_FILE" ]]; then
        rm "$FAST_SYSFS_MONITOR_RDY_FILE"
    fi

    file_exist=true
    for FILE in "${SYSFS_MONITOR_FILES[@]}"; do
        [ ! -f "$FILE" ]
        file_exist=false
        break
    done
    # In case one of the Sysfs monitor files was not created, 
    # or in case the first run file was not removed,
    # exit with error.
    if [ ! "$file_exist" ] ;then
        log_info "Error init. Sysfs Monitor files."
        exit 1
    fi

    log_info "Successfully init. Sysfs Monitor files."
}

# This function writes the current timestamp to the relevant file.
# Used by both hw-management service and sysfs monitor service.
refresh_sysfs_monitor_timestamps()
{
    local uptime_sec int_part frac_part current_time
    # Read uptime from /proc/uptime and extract integer and fractional parts.
    read -r uptime_sec _ </proc/uptime 2>/dev/null || uptime_sec="0.000"
    # Extract integer part of uptime.
    int_part=${uptime_sec%%.*}
    # Extract fractional part of uptime.
    frac_part=${uptime_sec#*.}
    # Take up to the first 3 digits of the fractional part.
    frac_part=${frac_part:0:3}
    # Default to 0 if fractional part is empty.
    frac_part=${frac_part:-0}
    # Pad fractional part with zeros if it has fewer than 3 digits.
    while [ ${#frac_part} -lt 3 ]; do frac_part="${frac_part}0"; done
    # Calculate current time in milliseconds.
    current_time=$(( int_part * 1000 + 10#$frac_part ))

    local last_reset_time_A last_reset_time_B
    read -r last_reset_time_A < "$SYSFS_MONITOR_RESET_FILE_A" 2>/dev/null || last_reset_time_A=0
    read -r last_reset_time_B < "$SYSFS_MONITOR_RESET_FILE_B" 2>/dev/null || last_reset_time_B=0
    # Determine which file was written most recently.
    if [ "$last_reset_time_A" -gt "$last_reset_time_B" ]; then
        # Write the current time to the less recently updated file (B).
        echo "$current_time" > "$SYSFS_MONITOR_RESET_FILE_B"
    else
        # Write the current time to the less recently updated file (A).
        echo "$current_time" > "$SYSFS_MONITOR_RESET_FILE_A"
    fi
}

# Create the missed out links due to lack of emulation
process_simx_links()
{
	local dir_list

	# Create the attributes in thermal and environment directories of hw-management.
        dir_list="thermal environment alarm"
        for i in $dir_list; do
                [ -f "$vm_vpd_path"/"$i" ] || continue
                while IFS=' ' read -r filename value; do
                        [ -z "$filename" ] && continue
                        [ -L "$hw_management_path"/"$i"/"$filename" ] && check_n_unlink "$hw_management_path"/"$i"/"$filename"
                        echo "$value" > "$hw_management_path"/"$i"/"$filename"
                done < "$vm_vpd_path"/"$i"
        done
}

# Check if file exists and create soft link
# $1 - file path
# $2 - link path
# return none
check_n_link()
{
    refresh_sysfs_monitor_timestamps
    if [ -f "$1" ];
    then
        ln -sf "$1" "$2"
        if  check_labels_enabled; then
            hw-management-labels-maker.sh "$2" "link" > /dev/null 2>&1 &
        fi
    fi
}

# Check if link exists and unlink it
# $1 - link path
# return none
check_n_unlink()
{
    if [ -L "$1" ];
    then
        unlink "$1"
        if check_labels_enabled; then
	    hw-management-labels-maker.sh "$1" "unlink" > /dev/null 2>&1 &
        fi
    fi
}

# Check if file not exists and create it
# $1 - file path
# $2 - default value
# return none
check_n_init()
{
	if [ ! -f $1 ]; then
		echo $2 > $1
	fi
}

# Read int val from file, inc it by val and save back
# value can negative
# $1 - counter file name
# $2 - value to add (can be < 0)
change_file_counter()
{
	file_name=$1
	val=$2
	[ -f "$file_name" ] && counter=$(< $file_name)
	counter=$((counter+val))
	if [ $counter -lt 0 ]; then
		counter=0
	fi
	echo $counter > $file_name
}

# Update counter, match attribute, unlock.
# $1 - file with counter
# $2 - value to update counter ( 1 increase, -1 decrease)
# $3 - file to match with the counter
# $4 - file to set according to the match ( 0 not matched, 1 matched)
unlock_service_state_change_update_and_match()
{
	update_file_name=$1
	val=$2
	match_file_name=$3
	set_file_name=$4
	local counter
	local match

	change_file_counter "$update_file_name" "$val"
	if [ ! -z "$3" ] && [ ! -z "$4" ]; then
		counter=$(< $update_file_name)
		match=$(< $match_file_name)
		if [ $counter -eq $match ]; then
			echo 1 > $set_file_name
		else
			echo 0 > $set_file_name
		fi
	fi
	/usr/bin/flock -u ${LOCKFD}
}

# Normalize I2C address from config (59 or 0x59) to 0xNN for connect_device/disconnect_device.
# $1 - raw address from config (59 or 0x59).
# Prints normalized address on stdout (e.g. 0x59). Zero-pads a single hex digit (5 -> 0x05).
i2c_config_addr_to_hex() {
	local raw="$1"
	local val="${raw,,}"   # convert to lowercase
	val="${val#0x}"
	if [ ${#val} -eq 1 ]; then
		val="0${val}"
	fi
	printf '0x%s\n' "$val"
}

# Check if module is loaded
# $1 - module name
# return 0 if module is loaded, 1 otherwise
is_module()
{
	/sbin/lsmod 2>/dev/null | grep -w "$1" > /dev/null
	RC=$?
	return $RC
}

# Connect device driver helper function. Returns 0 if device driver is connected, 1 otherwise.
# Poll every 100 ms for device driver connection.
# Input: 
# - $1 - device name
# - $2 - device address
# - $3 - device bus
# Output:
# - 0 - success
# - 1 - failure
# Max wait for I2C new_device driver connect (milliseconds); connect_device polls every 100 ms.
device_connect_delay_ms=400
device_connect_poll_step_ms=100
connect_device()
{
	find_i2c_bus
	addr=$(echo "$2" | tail -c +3)
	bus=$(($3+i2c_bus_offset))
	if [ -f /sys/bus/i2c/devices/i2c-"$bus"/new_device ]; then
		if [ ! -d /sys/bus/i2c/devices/$bus-00"$addr" ] &&
		   [ ! -d /sys/bus/i2c/devices/$bus-000"$addr" ]; then
		   	local device_connect_timer=$device_connect_delay_ms
			local step_sec
			step_sec=$(awk "BEGIN {printf \"%.3f\", $device_connect_poll_step_ms/1000}")
			echo "$1" "$2" > /sys/bus/i2c/devices/i2c-$bus/new_device
			while true
			do
				if [ -L /sys/bus/i2c/devices/$bus-00"$addr"/driver ] ||
				   [ -L /sys/bus/i2c/devices/$bus-000"$addr"/driver ]; then
					return 0
				fi
				device_connect_timer=$((device_connect_timer - device_connect_poll_step_ms))
				[ "$device_connect_timer" -lt 0 ] && break
				# We know that sleep is not accurate. But it is acceptable for this use case.
				sleep "$step_sec"
			done
			print_function_call "$0" "${FUNCNAME[0]}" \
				"bind timeout driver:$1 addr:$2 bus:$bus"
			return 1
		fi
	else
		print_function_call "$0" "${FUNCNAME[0]}" \
			"skip: missing i2c-$bus/new_device driver:$1 addr:$2"
	fi

	return 0
}

disconnect_device()
{
	find_i2c_bus
	addr=$(echo "$1" | tail -c +3)
	bus=$(($2+i2c_bus_offset))
	if [ -f /sys/bus/i2c/devices/i2c-"$bus"/delete_device ]; then
		
		if [ -d /sys/bus/i2c/devices/$bus-00"$addr" ] ||
		   [ -d /sys/bus/i2c/devices/$bus-000"$addr" ]; then
			print_function_call "$0" "${FUNCNAME[0]}" "addr:$1 bus:$bus"
			echo "$1" > /sys/bus/i2c/devices/i2c-$bus/delete_device
			return $?
		fi
	fi

	return 0
}

# Common retry helper function.
# Input:
# - $1 - user function to execute.
# - $2 - retry timeout delay window.
# - $3 - retry counter.
# - $4 - user log to be produced if user function failed (optional).
# - $5 - user parameter to execute.
# Output:
# - return code (0 - success; 1 - failure).
# Example:
# retry_helper find_regio_sysfs_path_helper 0.5 10 "mlxreg_io is not loaded"
function retry_helper()
{
	local user_func="$1"
	local retry_to="$2"
	local retry_cnt="$3"
	local user_log="$4"
	local user_param="$5"

	for ((i=0; i<${retry_cnt}; i+=1)); do
		$user_func $user_param
		if [ $? -eq 0 ]; then
			return 0
		fi
		sleep "$retry_to"
	done

	if [ ! -z "$$user_log" ]; then
		log_err "$user_log"
	fi
	print_function_call "$0" "${FUNCNAME[0]}" \
		"failed func:$user_func retries:$retry_cnt log:$user_log param:$user_param"

	return 1
}

# Set PSU fan speed
# Input:
# - $1 - psu name
# - $2 - psu speed
# Output:
# - none
psu_set_fan_speed()
{
	local addr=$(< $config_path/"$1"_i2c_addr)
	local bus=$(< $config_path/"$1"_i2c_bus)
	local fan_config_command=$(< $config_path/fan_config_command)
	local fan_speed_units=$(< $config_path/fan_speed_units)
	local fan_command=$(< $config_path/fan_command)
	local speed=$2

	print_function_call "$0" "${FUNCNAME[0]}" "psu:$1 speed:$speed bus:$bus addr:$addr"
	# Set fan speed units (percentage or RPM)
	i2cset -f -y "$bus" "$addr" "$fan_config_command" "$fan_speed_units" bp

	# Set fan speed
	i2cset -f -y "$bus" "$addr" "$fan_command" "${speed}" wp
}

# set fan min/max speed based on FAN number in drawer and FAN direaction
# $1 - FAN name in hw-mgmt. fan1, fan2, etc.
set_fan_speed_limits()
{
	local fan_name=$1

	# If fan not ready - nothing to do, return
	if [ ! -f $thermal_path/"$fan_name"_speed_get ]; then
		print_function_call "$0" "${FUNCNAME[0]}" "$fan_name skip: speed_get missing"
		return
	fi

	local fan_drwr_num=$(< $config_path/fan_drwr_num) 
	local max_tachos=$(< $config_path/max_tachos)
	local fan_min_fname fan_max_fname

	# If fan drwr num and max tachos are ready, set fan speed limits
	if [ -n "$fan_drwr_num" ] && [ -n "$max_tachos"  ] && [ "$fan_drwr_num" -ne 0 ]; then
		local fan_idx="${fan_name//[!0-9]/}"
		local fan_num_in_drwr=$((max_tachos / fan_drwr_num))
		local fan_in_drwr_pos=$(((fan_idx-1) % fan_num_in_drwr))
		local fan_drwr_idx=$(((fan_idx+1) / fan_num_in_drwr ))

		if [  $fan_in_drwr_pos -eq 0 ]; then
			fan_min_fname="fan_front_min_speed"
			fan_max_fname="fan_front_max_speed"
		else
			fan_min_fname="fan_rear_min_speed"
			fan_max_fname="fan_rear_max_speed"
		fi
	fi

	# Set fan speed limits. Check if exists separate Front/Rear fan speed limits.
	if [ -f "$config_path/$fan_min_fname" ] && [ -f "$config_path/$fan_max_fname" ]; then
		print_function_call "$0" "${FUNCNAME[0]}" \
			"$fan_name min:$fan_min_fname max:$fan_max_fname"
		check_n_link "$config_path"/"$fan_min_fname" "$thermal_path"/"$fan_name"_min
		check_n_link "$config_path"/"$fan_max_fname" "$thermal_path"/"$fan_name"_max
	else
		print_function_call "$0" "${FUNCNAME[0]}" "$fan_name using default fan_min/max_speed"
		check_n_link "$config_path"/fan_min_speed "$thermal_path"/"$fan_name"_min
		check_n_link "$config_path"/fan_max_speed "$thermal_path"/"$fan_name"_max
	fi
}

is_virtual_machine()
{
    if [ -n "$(lspci -vvv | grep SimX)" ]; then
        return 0
    else
        return 1
    fi
}

# Handle i2c bus add/remove.
# If we have some devices which should be connected to this bus - do it.
# $1 - i2c bus full address.
# $2 - i2c bus action type add/remove.
function handle_i2cbus_dev_action()
{
	i2c_busdev_path=$1
	i2c_busdev_action=$2

	print_function_call "$0" "${FUNCNAME[0]}" "path:$i2c_busdev_path action:$i2c_busdev_action"
	# Check if we have devices list which should be connected to dynamic i2c buses.
	if [ ! -f $config_path/i2c_bus_connect_devices ];
	then
		print_function_call "$0" "${FUNCNAME[0]}" "skip: no i2c_bus_connect_devices"
		return
	fi

	# Extract i2c bus index.
	i2cbus_regex="i2c-([0-9]+)$"
	[[ $i2c_busdev_path =~ $i2cbus_regex ]]
	if [[ "${#BASH_REMATCH[@]}" != 2 ]]; then
		print_function_call "$0" "${FUNCNAME[0]}" "skip: bus index not matched path:$i2c_busdev_path"
		return
	else
		i2cbus="${BASH_REMATCH[1]}"
	fi

	# Load i2c devices list which should be connected on demand..
	declare -a dynamic_i2c_bus_connect_table="($(< $config_path/i2c_bus_connect_devices))"

	# wait till i2c driver fully init
	sleep 20
	# Go over all devices and check if they should be connected to the current i2c bus.
	for ((i=0; i<${#dynamic_i2c_bus_connect_table[@]}; i+=4)); do
		if [ $i2cbus == "${dynamic_i2c_bus_connect_table[i+2]}" ];
		then
			if [ "$i2c_busdev_action" == "add" ]; then
				print_function_call "$0" "${FUNCNAME[0]}" \
					"add ${dynamic_i2c_bus_connect_table[i]} ${dynamic_i2c_bus_connect_table[i+1]} bus:$i2cbus"
				connect_device "${dynamic_i2c_bus_connect_table[i]}" "${dynamic_i2c_bus_connect_table[i+1]}" \
					"${dynamic_i2c_bus_connect_table[i+2]}"
			elif [ "$i2c_busdev_action" == "remove" ]; then
				print_function_call "$0" "${FUNCNAME[0]}" \
					"remove ${dynamic_i2c_bus_connect_table[i+1]} bus:$i2cbus"
				diconnect_device "${dynamic_i2c_bus_connect_table[i]}" "${dynamic_i2c_bus_connect_table[i+1]}" \
					"${dynamic_i2c_bus_connect_table[i+2]}"
			fi
		fi
	done
}

# Get device sensor name prefix, like voltmon{id}, by its i2c_busdev_path
# For name {devname}X returning name based on $config_path/i2c_bus_connect_devices file.
# For other names - just return voltmon{id} string.
# $1 - device name
# $2 - path to sensor in sysfs
# return sensor name if match is found or undefined in other case.
function get_i2c_busdev_name()
{
	dev_name=$1
	i2c_busdev_path=$2

	# Check if we have devices list which can be connected with name translation.
	if [  -f $config_path/i2c_bus_connect_devices ] || [ -f "$devtree_file" ];
	then
		# Load i2c devices list which should be connected on demand.
		if [ -f "$devtree_file" ]; then
			declare -a dynamic_i2c_bus_connect_table=($(<"$devtree_file"))
		else
			declare -a dynamic_i2c_bus_connect_table="($(< $config_path/i2c_bus_connect_devices))"
		fi

		# extract i2c bud/dev addr from device sysfs path ( match for i2c-bus/{bus}-{addr} )
		i2caddr_regex="i2c-[0-9]+/([0-9]+)-00([a-zA-Z0-9]+)/"
		[[ $i2c_busdev_path =~ $i2caddr_regex ]]
		if [ "${#BASH_REMATCH[@]}" != 3 ]; then
			# not matched
			echo "$dev_name"
			return
		else
			i2cbus="${BASH_REMATCH[1]}"
			i2caddr="0x${BASH_REMATCH[2]}"
			find_i2c_bus
			i2cbus=$(($i2cbus-$i2c_bus_offset))
		fi

		for ((i=0; i<${#dynamic_i2c_bus_connect_table[@]}; i+=4)); do
			# match devi ce by i2c bus/addr
			if [ $i2cbus == "${dynamic_i2c_bus_connect_table[i+2]}" ] && [ $i2caddr == "${dynamic_i2c_bus_connect_table[i+1]}" ];
			then
				dev_name="${dynamic_i2c_bus_connect_table[i+3]}"
				if [ $dev_name == "NA" ]; then 
					print_function_call "$0" "${FUNCNAME[0]}" \
						"NA bus:$i2cbus addr:$i2caddr path:$i2c_busdev_path"
					echo "undefined"
				else
					echo "$dev_name"
				fi
				return
			fi
		done
	fi

	# we not matched i2c device with dev_list file or file not exist
	# returning passed "devname" name or "undefined" in case if passed '{devtype}X"
	if [ ${dev_name:0-1} == "X" ];
	then
		print_function_call "$0" "${FUNCNAME[0]}" "undefined suffixX name:$1 path:$i2c_busdev_path"
		dev_name="undefined"
	fi

	echo "$dev_name"
}

# Get device driver name from devtree based on device i2c bus and address
# $1 - device i2c bus
# $2 - device i2c address
# return device driver name if match is found or empty string in other case.
get_devtree_device_driver_name()
{
	local i2c_bus=$1
	local i2c_address=$2

	if [ -f "$devtree_file" ]; then
		declare -a devtree_table=($(<"$devtree_file"))
	else
		print_function_call "$0" "${FUNCNAME[0]}" "no devtree bus:$i2c_bus addr:$i2c_address"
		echo ""
		return
	fi

	for ((i=0; i<${#devtree_table[@]}; i+=4)); do
		if [ "$i2c_bus" == "${devtree_table[i+2]}" ] && [ "$i2c_address" == "${devtree_table[i+1]}" ];
		then
			echo "${devtree_table[i]}"
			return
		fi
	done

	echo ""
}

find_dpu_slot_from_i2c_bus()
{
    local input_bus_num=$1
    local slot_num=""
    local dpu_bus_off=$(<$config_path/dpu_bus_off)
    local dpu_num=$(<$config_path/dpu_num)
    local i2c_bus_offset=$(<$config_path/i2c_bus_offset)

    if [ $input_bus_num -lt $dpu_bus_off ] ||
       [ $input_bus_num -gt $((dpu_bus_off+dpu_num+1)) ]; then
        slot_num=""
    else
        slot_num=$((input_bus_num-dpu_bus_off+i2c_bus_offset+1))
    fi

    echo "$slot_num"
}

find_dpu_slot()
{
	local path="$1"
	i2c_bus_offset=$(<$config_path/i2c_bus_offset)
	dpu_bus_off=$(<$config_path/dpu_bus_off)
	input_bus_num=$(echo "$path" | xargs dirname | xargs basename | cut -d"-" -f2)
	slot_num=$((input_bus_num-dpu_bus_off+i2c_bus_offset+1))
	echo "$slot_num"
}

find_dpu_hotplug_slot()
{
	local path="$1"

	slot_num=$(echo "$path" | xargs dirname | xargs dirname | xargs basename | cut -d"." -f2)
	echo "$slot_num"
}

create_hotplug_smart_switch_event_files()
{
	local dpu2host_event_file="$1"
	local dpu_event_file="$2"

	print_function_call "$0" "${FUNCNAME[0]}" "dpu2host:$dpu2host_event_file dpu:$dpu_event_file"

	declare -a dpu2host_event_table="($(< $dpu2host_event_file))"
	declare -a dpu_event_table="($(< $dpu_event_file))"

	dpu_num=($(< $config_path/dpu_num))

	for i in ${!dpu2host_event_table[@]}; do
		check_n_init "$events_path/${dpu2host_event_table[$i]}" 0
	done

	dpu_num=$(<"$config_path"/dpu_num)
	for ((i=1; i<=dpu_num; i+=1)); do
		if [ ! -d "$hw_management_path/dpu"$i"/events" ]; then
			mkdir "$hw_management_path/dpu"$i"/events"
		fi
		for j in ${!dpu_event_table[@]}; do
			if [ ! -f $hw_management_path/dpu"$i"/events/${dpu_event_table[$j]} ]; then
				check_n_init $hw_management_path/dpu"$i"/events/${dpu_event_table[$j]} 0
			fi
		done
	done
}

# Link hotplug sysfs attribute and mirror active state to events
#    1 - Creating symlink to target status file
#    2 - Mirroring active state to event file
# $1 - hwmon base path (no trailing slash)
# $2 - sysfs attribute name (e.g. fan1, lc2_active)
# $3 - status symlink target (thermal_path or system_path)
# $4 - eventfile name under events_path
# Returns 0 if sysfs attribute exists, 1 otherwise.
init_hotplug_sysfs_event()
{
	local hwmon_path="$1"
	local attr="$2"
	local status_link="$3"
	local event_name="$4"
	local event
	local src="${hwmon_path}/${attr}"

	if [ ! -f "$src" ]; then
		print_function_call "$0" "${FUNCNAME[0]}" \
			"missing $src attr:$attr event:$event_name"
		return 1
	fi
	check_n_link "$src" "$status_link"
	event=$(< "$status_link")
	print_function_call "$0" "${FUNCNAME[0]}" \
		"attr:$attr event:$event_name val:$event link:$status_link"
	if [ "$event" -eq 1 ]; then
		echo 1 > "$events_path/$event_name"
	fi
	return 0
}

# Unlink hotplug sysfs attribute and mirror active state from events.
#    1 - Unlinking symlink to target status
#    2 - Clearing event file
# $1 - hwmon base path (no trailing slash)
# $2 - sysfs attribute name (e.g. fan1, lc2_active)
# $3 - status symlink target (thermal_path or system_path)
# $4 - eventfile name under events_path
# Returns 0 if sysfs attribute exists, 1 otherwise.
deinit_hotplug_sysfs_event()
{
	local hwmon_path="$1"
	local attr="$2"
	local status_link="$3"
	local event_name="$4"

	print_function_call "$0" "${FUNCNAME[0]}" "attr:$attr event:$event_name"
	check_n_unlink "$status_link"
	echo 0 > "$events_path/$event_name"
}

init_hotplug_dpu_events()
{
	local event_file="$1"
	local path="$2"
	local slot_num="$3"
	local e_path
	local s_path
	local i2c_bus
	local plat_drv_path="/sys/devices/platform/mlxplat/i2c_mlxcpld.1/i2c-1"
	local hwmon_path="mlxreg-hotplug.$slot_num/hwmon/hwmon*"

	print_function_call "$0" "${FUNCNAME[0]}" "slot:$slot_num file:$event_file"
	declare -a event_table="($(< $event_file))"

	if [ $slot_num -ne 0 ]; then
		# The events are for dpu hotplug attributes
		e_path="$hw_management_path/dpu$slot_num/events"
		s_path="$hw_management_path/dpu$slot_num/system"
		i2c_bus=$(($(< $config_path/dpu_bus_off)+$slot_num-1))
		path="$plat_drv_path/i2c-$i2c_bus/$i2c_bus-0068/$hwmon_path"
	else
		# The events are for dpu ready/shutdown attributes
		e_path="$events_path"
		s_path="$system_path"
	fi

	for i in ${!event_table[@]}; do
		if [ -f $path/${event_table[$i]} ]; then
			if [ $slot_num -eq 0 ]; then
				check_n_link "$path"/${event_table[$i]} "$s_path"/${event_table[$i]}
			fi
			event=$(< $path/${event_table[$i]})
			echo $event > $e_path/${event_table[$i]}
		fi
	done
}

deinit_hotplug_dpu_events()
{
	local event_file="$1"
	local slot_num="$2"
	local s_path

	print_function_call "$0" "${FUNCNAME[0]}" "slot:$slot_num file:$event_file"
	declare -a event_table="($(< $event_file))"

	if [ $slot_num -ne 0 ]; then
		s_path=$system_path
	else
		s_path="$hw_management_path/dpu$slot_num/system_path"
	fi

	for i in ${!event_table[@]}; do
		check_n_unlink "$s_path"/${event_table[$i]}
	done
}

connect_underlying_devices()
{
	local bus="$1"

	print_function_call "$0" "${FUNCNAME[0]}" "bus:$bus"
	if [ ! -f $config_path/i2c_underlying_devices ]; then
		print_function_call "$0" "${FUNCNAME[0]}" "skip: no i2c_underlying_devices bus:$bus"
		return
	fi

	declare -a card_connect_table="($(< $config_path/i2c_underlying_devices))"

	for ((i=0; i<${#card_connect_table[@]}; i+=4)); do
		addr="${card_connect_table[i+2]}"
		if [ ! -d /sys/bus/i2c/devices/$bus-00"$addr" ] &&
		   [ ! -d /sys/bus/i2c/devices/$bus-000"$addr" ]; then
			echo "${card_connect_table[i]}" "$addr" > /sys/bus/i2c/devices/i2c-$bus/new_device
		fi
	done
}

disconnect_underlying_devices()
{
	local bus="$1"

	print_function_call "$0" "${FUNCNAME[0]}" "bus:$bus"
	if [ ! -f $config_path/i2c_underlying_devices ]; then
		print_function_call "$0" "${FUNCNAME[0]}" "skip: no i2c_underlying_devices bus:$bus"
		return
	fi

	declare -a card_connect_table="($(< $config_path/i2c_underlying_devices))"

	for ((i=0; i<${#card_connect_table[@]}; i+=4)); do
		addr="${card_connect_table[i+2]}"
		if [ -d /sys/bus/i2c/devices/$bus-00"$addr" ] &&
		   [ -d /sys/bus/i2c/devices/$bus-000"$addr" ]; then
			echo "$addr" > /sys/bus/i2c/devices/i2c-$bus/delete_device
		fi
	done
}

connect_dynamic_board_devices()
{
	local board_name="$1"
	local device_connect_retry=2

	print_function_call "$0" "${FUNCNAME[0]}" "board:$board_name"
	if [ ! -f "$dynamic_boards_path"/"$board_name" ]; then
		print_function_call "$0" "${FUNCNAME[0]}" "skip: missing $dynamic_boards_path/$board_name"
		return
	fi

	declare -a board_connect_table=($(<"$dynamic_boards_path"/"$board_name"))

	for ((i=0; i<${#board_connect_table[@]}; i+=4)); do
		for ((j=0; j<${device_connect_retry}; j++)); do
			connect_device "${board_connect_table[i]}" "${board_connect_table[i+1]}" \
					"${board_connect_table[i+2]}"
			if [ $? -eq 0 ]; then
				print_function_call "$0" "${FUNCNAME[0]}" \
					"ok ${board_connect_table[i]} ${board_connect_table[i+1]} bus:${board_connect_table[i+2]} tries:$((j+1))"
				break;
			fi
			disconnect_device "${board_connect_table[i+1]}" "${board_connect_table[i+2]}"
		done
	done
}

disconnect_dynamic_board_devices()
{
	local board_name="$1"

	print_function_call "$0" "${FUNCNAME[0]}" "board:$board_name"
	if [ ! -f "$dynamic_boards_path"/"$board_name" ]; then
		print_function_call "$0" "${FUNCNAME[0]}" "skip: missing $dynamic_boards_path/$board_name"
		return
	fi

	declare -a board_connect_table=($(<"$dynamic_boards_path"/"$board_name"))

	for ((i=0; i<${#board_connect_table[@]}; i+=4)); do
		disconnect_device "${board_connect_table[i+1]}" "${board_connect_table[i+2]}"
	done
}

load_dpu_sensors()
{
	local dpu_num=$1
	local dpu_ready

	print_function_call "$0" "${FUNCNAME[0]}" "dpu:$dpu_num"
	if [ -f $hw_management_path/system/dpu${dpu_num}_ready ]; then
		dpu_ready=$(< $hw_management_path/system/dpu${dpu_num}_ready)
		if [ ${dpu_ready} -eq 1 ]; then
			print_function_call "$0" "${FUNCNAME[0]}" "dpu:$dpu_num ready, connecting"
			if [ -e "$devtree_file" ]; then
				connect_dynamic_board_devices "dpu_board""$dpu_num"
			fi
		fi
	fi
}

get_ui_tree_archive_file()
{
	if [ ! -z $ui_tree_archive ]; then
		echo $ui_tree_archive
	fi

	ui_tree_archive="/etc/hw-management-sensors/ui_tree_"$ui_tree_sku".tar.gz"

	[ -f "$board_type_file" ] && board_type=$(< $board_type_file) || board_type="Unknown"

	# Validate label archive file.
	case $ui_tree_sku in
	HI162|HI166|HI167|HI169|HI170|HI175)
		# Check if raa228000 converter present on expected i2c addr 12-0060
		# if 'yes' - we should use special ui file
		i2cdetect -y -a -r 12 0x60 0x60 | grep -q -- "--"
		if [ $? -eq 1 ]; then
			ui_tree_archive="/etc/hw-management-sensors/ui_tree_"$ui_tree_sku"_1.tar.gz"
		fi
		;;
	*)
		;;
	esac
	echo $ui_tree_archive
}

# Due to a very rare race condition in the kernel, mlxreg-dpu devices fail
# to instantiate during the kernel initialization. This function will try
# to re-instantiate if there was a failure. Needs to be invoked from
# hw-management-start-post.sh
check_and_recreate_dpu_devices()
{
	print_function_call "$0" "${FUNCNAME[0]}" "entering..."
	for bus in {18..21}; do
		if ! ls /sys/bus/i2c/devices/${bus}-0068/mlxreg-io* >/dev/null 2>&1; then
			log_info "Device mlxreg-io* not found on i2c-$bus. Recreating device..."
			# Delete the device on this bus with address 0x68
			echo 0x68 > /sys/bus/i2c/devices/i2c-${bus}/delete_device >/dev/null 2>&1
			# Create the device again
			echo "mlxreg-dpu 0x68" > /sys/bus/i2c/devices/i2c-${bus}/new_device >/dev/null 2>&1
		else
			log_info "Found mlxreg-io on i2c-$bus"
		fi
	done
}

# Due to some delay in hardware, in some switches it has been observed that
# cable cartridge eeprom initialization fails during the startup. This
# function will try to re-instantiate if there was a failure. Needs to be
# invoked from hw-management-start-post.sh
check_and_recreate_cable_cartridge_eeprom()
{
	for bus in {35..38}; do
		if ! ls /sys/bus/i2c/devices/${bus}-0050/eeprom >/dev/null 2>&1; then
			log_info "Cable cartridge eeprom not found on i2c-$bus. Recreating device..."
			# Delete the device on this bus with address 0x68
			echo 0x50 > /sys/bus/i2c/devices/i2c-${bus}/delete_device 2>/dev/null
			# Create the device again
			echo "24c02 0x50" > /sys/bus/i2c/devices/i2c-${bus}/new_device 2>/dev/null
		else
			log_info "Found cable cartridge eeprom on i2c-$bus"
		fi
	done
}

run_fixup_script()
{
	local status
	local stage=$1

	print_function_call "$0" "${FUNCNAME[0]}" "stage:$stage"
	if [ -x ${fixup_hook_script} ] && [ -s ${fixup_hook_script} ]; then
		${fixup_hook_script} $stage
		status=$?
		log_info "${stage}-init fixup hook completed with exit status $status"
		echo $status > ${config_path}/fixup-status-${stage}
	fi
}

check_asic_chipup_status()
{
	local chipup_status=0

	if [ -f "$asic_chipup_status" ]; then
		chipup_status=$(< "$asic_chipup_status")
		print_function_call "$0" "${FUNCNAME[0]}" "status:$chipup_status"
		if [ $chipup_status -eq 1 ]; then
			return 0
		fi
	else
		print_function_call "$0" "${FUNCNAME[0]}" "missing $asic_chipup_status"
	fi
	return 1
}

# Return 0 if the SDK has initialized the ASIC (sx_core exposes the ASIC
# temperature label only while the SDK is up). Used to decide whether the
# chipup state saved in /run by a previous stop is still valid: if the SDK is
# not running, creating mlxsw_minimal now would race with the SDK start-up reset
# (MRSR) and leave the driver latched in FW status RUNNING_RESET (0 RPM / 0 C).
# The sxcore add event does the chipup once the SDK is initialized.
check_sdk_asic_started()
{
	local asic_idx=${1:-0}

	if [ -f "/sys/module/sx_core/asic${asic_idx}/temperature/label" ]; then
		return 0
	fi
	print_function_call "$0" "${FUNCNAME[0]}" "SDK not started for asic:$asic_idx"
	return 1
}

# Return 0 if the chipup state saved in /run by a previous stop can be restored
# on start. Normally the SDK must be up (see check_sdk_asic_started). CI and
# verification OSes (/etc/autochipup) bring up mlxsw_minimal by hw-management
# chipup without the SDK, so no sxcore add event follows and the saved state
# must be restored unconditionally. If the SDK does start later there, the
# sxcore add event re-probes the device.
check_asic_chipup_restore_allowed()
{
	if [ -f /etc/autochipup ]; then
		print_function_call "$0" "${FUNCNAME[0]}" "autochipup"
		return 0
	fi
	check_sdk_asic_started 0
}

# SODIMM temperatures (C) for setting in scale 1000
SODIMM_TEMP_CRIT=95000
SODIMM_TEMP_MAX=85000
SODIMM_TEMP_MIN=0
SODIMM_TEMP_HYST=6000

set_sodimm_temp_limits()
{
	# SODIMM temp reading is not supported on Broadwell-DE Comex
	# and on BF# Comex.
	# Broadwell-DE Comex can be installed interchangeably with new
	# Coffee Lake Comex on part of systems e.g. on SN3700.
	# Thus check by CPU type and not by system type.
	# JC42 driver is not relevant on systems with DDR5 DRAM
	case $cpu_type in
		$BDW_CPU|$BF3_CPU|$AMD_V3000_CPU|$AMD_FRNG_CPU)
			print_function_call "$0" "${FUNCNAME[0]}" "skip cpu_type:$cpu_type"
			return 0
			;;
		*)
			;;
	esac

	if [ ! -d /sys/bus/i2c/drivers/jc42 ]; then
		modprobe jc42 > /dev/null 2>&1
		rc=$?
		if [ $rc -eq 0 ]; then
			while : ; do
				sleep 1
				[[ -d /sys/bus/i2c/drivers/jc42 ]] && break
			done
		else
			print_function_call "$0" "${FUNCNAME[0]}" "jc42 modprobe failed rc:$rc"
			return 1
		fi
	fi

	for temp_sens in /sys/bus/i2c/drivers/jc42/[0-9]*-*; do
		# Skip if the sensor path does not exist or lacks a hwmon subdirectory
		[[ -e "$temp_sens" && -d "$temp_sens/hwmon" ]] || continue

		echo "$SODIMM_TEMP_CRIT" > "$temp_sens"/hwmon/hwmon*/temp1_crit
		echo "$SODIMM_TEMP_MAX"  > "$temp_sens"/hwmon/hwmon*/temp1_max
		echo "$SODIMM_TEMP_MIN"  > "$temp_sens"/hwmon/hwmon*/temp1_min
		echo "$SODIMM_TEMP_HYST" > "$temp_sens"/hwmon/hwmon*/temp1_crit_hyst
	done

	print_function_call "$0" "${FUNCNAME[0]}" "limits applied"
	return 0
}


# Start i2c trace (ftrace i2c event class under tracefs).
KERN_TRACE_FS="/sys/kernel/debug/tracing"
I2C_TRACE_LOG="/var/log/hw-mgmt-i2c-trace.log"
# Bound the per-CPU ftrace ring buffer so a stuck or looping bus cannot grow the
# captured trace without limit. Applied to both the boot-wide tracer and the
# chipup tracer. This is the primary size cap: it bounds every "cat trace" dump
# regardless of how long the tracer runs.
I2C_TRACE_BUF_SIZE_KB=1024
start_i2c_trace() {
	if [ ! -d "$KERN_TRACE_FS/events/i2c" ]; then
		print_function_call "$0" "${FUNCNAME[0]}" "skip: not enabled in kernel"
		return
	fi

	# Already running: do not reconfigure (another tool may have enabled it with
	# different buffer/filters; re-applying could fight that consumer).
	if [ "$(< "$KERN_TRACE_FS"/events/i2c/enable)" -eq 1 ]; then
		print_function_call "$0" "${FUNCNAME[0]}" "skip: already running"
		return
	fi

	# Bound the ring buffer size (per-CPU) so the capture cannot grow unbounded.
	echo "$I2C_TRACE_BUF_SIZE_KB" > "$KERN_TRACE_FS"/buffer_size_kb 2>/dev/null || true
	# reset i2c trace
	echo 0 > "$KERN_TRACE_FS"/events/i2c/enable
	# clear i2c trace buffer
	echo 0 > "$KERN_TRACE_FS"/trace
	# set i2c trace filter (only where the kernel exposes per-event filter files)
	echo "adapter_nr!=1" > "$KERN_TRACE_FS"/events/i2c/filter  2>/dev/null || true
	echo "adapter_nr!=1" > "$KERN_TRACE_FS"/events/i2c/i2c_write/filter  2>/dev/null || true
	echo "adapter_nr!=1" > "$KERN_TRACE_FS"/events/i2c/i2c_read/filter  2>/dev/null || true
	echo "adapter_nr!=1" > "$KERN_TRACE_FS"/events/i2c/i2c_result/filter  2>/dev/null || true
	echo "adapter_nr!=1" > "$KERN_TRACE_FS"/events/i2c/i2c_reply/filter  2>/dev/null || true
	# enable (start)i2c trace
	echo 1 > "$KERN_TRACE_FS"/events/i2c/enable
	echo "================================================" >> "$I2C_TRACE_LOG"
	echo "Trace "`date '+%Y-%m-%d %H:%M:%S'`" start" >> "$I2C_TRACE_LOG"
	echo "================================================" >> "$I2C_TRACE_LOG"
	print_function_call "$0" "${FUNCNAME[0]}" "start"
}

# Stop i2c trace
stop_i2c_trace() {
	# check if i2c trace available
	if [ ! -f "$KERN_TRACE_FS"/events/i2c/enable ]; then
		print_function_call "$0" "${FUNCNAME[0]}" "skip: not enabled in kernel"
		return
	fi
	# check if trace is running (/sys/kernel/debug/tracing/events/i2c/enable == 1)
	if [ "$(cat "$KERN_TRACE_FS"/events/i2c/enable)" -eq 0 ]; then
		print_function_call "$0" "${FUNCNAME[0]}" "skip: not running"
		return
	fi
	# disable (stop) i2c trace
	echo 0 > "$KERN_TRACE_FS"/events/i2c/enable
	# save i2c trace to file
	cat "$KERN_TRACE_FS"/trace >> "$I2C_TRACE_LOG"
	# clear i2c trace buffer
	echo 0 > "$KERN_TRACE_FS"/trace
	print_function_call "$0" "${FUNCNAME[0]}" "stop, saved:$I2C_TRACE_LOG"

	echo "================================================" >> "$I2C_TRACE_LOG"
	echo "Trace "`date '+%Y-%m-%d %H:%M:%S'`" end" >> "$I2C_TRACE_LOG"
	echo "================================================" >> "$I2C_TRACE_LOG"
}

# Snapshot the boot-wide (top-level) I2C trace buffer into the trace log, tagged
# with the supplied reason, then clear the buffer so the tracer keeps running
# with a fresh window.
#
# Unlike stop_i2c_trace this does NOT disable the tracer: it is meant to be
# called mid-boot to preserve evidence for a device other than the ASIC
# (mlxsw_minimal), e.g. a device that fails to connect in connect_platform, so
# the failure context is not lost when the (now bounded) ring buffer wraps or
# when the final stop_i2c_trace dump happens much later. The chipup path has its
# own dedicated tracer (start/save/stop_chipup_i2c_trace) and does not use this.
# $1 - human-readable reason written as a delimiter before the trace data.
save_i2c_trace_on_failure() {
	local reason="${1:-unspecified failure}"

	# Only act when the boot-wide tracer is available and actually running.
	[ -f "$KERN_TRACE_FS"/events/i2c/enable ] || return
	[ "$(cat "$KERN_TRACE_FS"/events/i2c/enable 2>/dev/null)" = "1" ] || return

	echo "# --- i2c trace saved on: ${reason} ($(date '+%Y-%m-%d %H:%M:%S')) ---" >> "$I2C_TRACE_LOG"
	cat "$KERN_TRACE_FS"/trace >> "$I2C_TRACE_LOG" 2>/dev/null
	# Clear so the tracer continues with a fresh, bounded window (and the final
	# stop_i2c_trace dump does not duplicate what we just saved).
	echo 0 > "$KERN_TRACE_FS"/trace 2>/dev/null
	print_function_call "$0" "${FUNCNAME[0]}" "saved reason:$reason"
}

# Chipup I2C tracer.
#
# The chipup tracer runs on its own ftrace instance so it never disturbs the
# boot-wide tracer (start_i2c_trace/stop_i2c_trace), which uses the top-level
# tracing instance. This matters because chipup is triggered asynchronously
# (sx-core udev event) and may run while do_start's boot-wide tracer is active;
# sharing the single top-level buffer/filter/enable would clobber it.
#
# start_chipup_i2c_trace stores the tracing directory in CHIPUP_TRACE_DIR
# (empty when tracing could not be started). The ftrace instance name includes
# the ASIC index so concurrent chipup on multi-ASIC platforms do not share one
# buffer.
# Default filter: capture all CPLD bridge child adapters (i2c-2 and up), not
# just the ASIC bus, so bus-wide contention is visible. i2c-0 (CPU SMBus) and
# i2c-1 (bridge parent) are excluded as noise.
CHIPUP_I2C_TRACE_FILTER="adapter_nr>=2"
CHIPUP_TRACE_DIR=""
CHIPUP_I2C_TRACE_INSTANCE=""

start_chipup_i2c_trace() {
	local asic_index="${1:-0}"

	CHIPUP_TRACE_DIR=""
	CHIPUP_I2C_TRACE_INSTANCE="$KERN_TRACE_FS/instances/hwmgmt_chipup_${asic_index}"

	if [ ! -d "$KERN_TRACE_FS/events/i2c" ]; then
		print_function_call "$0" "${FUNCNAME[0]}" "skip: no i2c events asic:$asic_index"
		return
	fi

	# Preferred: dedicated, isolated ftrace instance per ASIC.
	if [ -d "$KERN_TRACE_FS/instances" ] &&
	   mkdir -p "$CHIPUP_I2C_TRACE_INSTANCE" 2>/dev/null &&
	   [ -d "$CHIPUP_I2C_TRACE_INSTANCE/events/i2c" ]; then
		CHIPUP_TRACE_DIR="$CHIPUP_I2C_TRACE_INSTANCE"
	# Fallback: top-level instance, but only when the boot-wide tracer is not
	# already running, otherwise skip entirely to avoid clobbering it.
	elif [ "$(cat "$KERN_TRACE_FS"/events/i2c/enable 2>/dev/null)" = "0" ]; then
		CHIPUP_TRACE_DIR="$KERN_TRACE_FS"
	else
		print_function_call "$0" "${FUNCNAME[0]}" \
			"skip: boot tracer busy asic:$asic_index"
		return
	fi

	echo 0 > "$CHIPUP_TRACE_DIR"/events/i2c/enable 2>/dev/null
	echo 0 > "$CHIPUP_TRACE_DIR"/trace 2>/dev/null
	# Bound the ring buffer size (per-CPU) so a stuck bus during chipup retries
	# cannot grow the capture without limit.
	echo "$I2C_TRACE_BUF_SIZE_KB" > "$CHIPUP_TRACE_DIR"/buffer_size_kb 2>/dev/null || true
	echo "$CHIPUP_I2C_TRACE_FILTER" > "$CHIPUP_TRACE_DIR"/events/i2c/filter 2>/dev/null || true
	echo 1 > "$CHIPUP_TRACE_DIR"/events/i2c/enable 2>/dev/null
	print_function_call "$0" "${FUNCNAME[0]}" "started asic:$asic_index dir:$CHIPUP_TRACE_DIR"
}

# Append the current chipup trace buffer to the log and clear it (called
# between retries so each attempt is recorded separately).
# $1 - attempt number (optional, written as a delimiter before the trace data).
save_chipup_i2c_trace() {
	local attempt="${1:-}"

	[ -n "$CHIPUP_TRACE_DIR" ] || return
	print_function_call "$0" "${FUNCNAME[0]}" "attempt:${attempt:-na} dir:$CHIPUP_TRACE_DIR"
	if [ -n "$attempt" ]; then
		echo "# --- chipup attempt ${attempt} ---" >> /var/log/chipup_i2c_trace_log
	fi
	cat "$CHIPUP_TRACE_DIR"/trace >> /var/log/chipup_i2c_trace_log 2>/dev/null
	echo 0 > "$CHIPUP_TRACE_DIR"/trace 2>/dev/null
}

# Stop the chipup tracer and release the dedicated instance (if one was used).
stop_chipup_i2c_trace() {
	[ -n "$CHIPUP_TRACE_DIR" ] || return
	print_function_call "$0" "${FUNCNAME[0]}" "dir:$CHIPUP_TRACE_DIR"
	echo 0 > "$CHIPUP_TRACE_DIR"/events/i2c/enable 2>/dev/null
	if [ "$CHIPUP_TRACE_DIR" = "$CHIPUP_I2C_TRACE_INSTANCE" ]; then
		rmdir "$CHIPUP_I2C_TRACE_INSTANCE" 2>/dev/null || true
	fi
	CHIPUP_TRACE_DIR=""
}

# PSU VPD I2C tracer.
#
# PSU VPD reads run from udev and can overlap the boot-wide tracer and a chipup
# tracer. Each read gets its own ftrace instance (instances/hwmgmt_psu_<name>_<pid>)
# so start/stop never change the top-level events/i2c enable, filter, or buffer.
# There is no top-level fallback: if instances are unavailable the read is not
# traced, rather than taking a tracer another path still owns.
#
# start_psu_vpd_i2c_trace stores the instance directory in PSU_VPD_TRACE_DIR
# (empty when tracing was not started). stop_psu_vpd_i2c_trace dumps that buffer
# to I2C_TRACE_LOG and removes the instance.
# $1 - PSU name, used in the instance directory name.
# $2 - I2C adapter number. Only this adapter is recorded (adapter_nr==bus).
PSU_VPD_TRACE_DIR=""

start_psu_vpd_i2c_trace() {
	local psu_name="$1"
	local bus="$2"
	local tag instance

	PSU_VPD_TRACE_DIR=""

	if [ ! -d "$KERN_TRACE_FS/instances" ]; then
		print_function_call "$0" "${FUNCNAME[0]}" "skip: no trace instances psu:$psu_name"
		return
	fi
	if [[ ! "$bus" =~ ^[0-9]+$ ]]; then
		print_function_call "$0" "${FUNCNAME[0]}" "skip: bad bus psu:$psu_name bus:$bus"
		return
	fi

	tag=$(printf '%s' "$psu_name" | tr -c '[:alnum:]' '_')
	instance="$KERN_TRACE_FS/instances/hwmgmt_psu_${tag}_$$"
	if ! mkdir -p "$instance" 2>/dev/null || [ ! -d "$instance/events/i2c" ]; then
		rmdir "$instance" 2>/dev/null || true
		print_function_call "$0" "${FUNCNAME[0]}" "skip: instance failed psu:$psu_name"
		return
	fi

	echo 0 > "$instance"/events/i2c/enable 2>/dev/null
	echo 0 > "$instance"/trace 2>/dev/null
	# Bound the ring buffer size (per-CPU), same cap as the boot-wide tracer.
	echo "$I2C_TRACE_BUF_SIZE_KB" > "$instance"/buffer_size_kb 2>/dev/null || true
	echo "adapter_nr==$bus" > "$instance"/events/i2c/filter 2>/dev/null || true
	if ! echo 1 > "$instance"/events/i2c/enable 2>/dev/null; then
		rmdir "$instance" 2>/dev/null || true
		print_function_call "$0" "${FUNCNAME[0]}" "skip: enable failed psu:$psu_name"
		return
	fi
	PSU_VPD_TRACE_DIR="$instance"
	print_function_call "$0" "${FUNCNAME[0]}" "started psu:$psu_name bus:$bus dir:$instance"
}

# Dump the PSU VPD instance buffer into the I2C trace log and remove the instance.
# A flock on the log keeps concurrent PSU reads from interleaving lines.
# $1 - reason written into the log banner (PSU name, bus, result).
stop_psu_vpd_i2c_trace() {
	local reason="${1:-psu vpd}"

	[ -n "$PSU_VPD_TRACE_DIR" ] || return
	print_function_call "$0" "${FUNCNAME[0]}" "dir:$PSU_VPD_TRACE_DIR reason:$reason"
	echo 0 > "$PSU_VPD_TRACE_DIR"/events/i2c/enable 2>/dev/null
	(
		/usr/bin/flock -x 9 || true
		echo "================================================" >&9
		echo "PSU VPD $(date '+%Y-%m-%d %H:%M:%S') ${reason}" >&9
		echo "================================================" >&9
		cat "$PSU_VPD_TRACE_DIR"/trace >&9 2>/dev/null
		echo "================================================" >&9
		echo "PSU VPD $(date '+%Y-%m-%d %H:%M:%S') end" >&9
		echo "================================================" >&9
	) 9>>"$I2C_TRACE_LOG"
	rmdir "$PSU_VPD_TRACE_DIR" 2>/dev/null || true
	PSU_VPD_TRACE_DIR=""
}

# Print function trace to the log file(s)
# log file is in /var/log/hw-mgmt.trace.log. Log rotation: maximum 3 rotated files, 2 MiB each (see logrotate).
# log rotation is implemented by logrotate. See configuration file /etc/logrotate.d/hw-mgmt-trace
# Arguments:
# $1 - script name
# $2 - function name
# $3 - arguments (optional). Type: string.
print_function_call() {
	local script_name
	local function_name
	local argument
	local TS LOG_FILE
	local PID

	script_name="${1##*/}" # Script name
	function_name="$2" # Function name
	argument="$3" # Arguments
	PID="$$" # Process ID
	# TS format is %Y_%m_%d_%H-%M-%S.%3N (23 chars).
	TS="$(date +'%Y_%m_%d_%H-%M-%S.%3N')" # Timestamp
	LOG_FILE="/var/log/hw-mgmt.trace.log" # Log file

	printf "%s(%s) [%s]: %s %s\n" \
		"$script_name" \
		"$PID" \
		"$TS" \
		"$function_name" \
		"$argument" >> "$LOG_FILE"
}

# Check fan presence. fanX_status is linked to the CPLD hotplug attribute, so
# it always reflects the current state, unlike the cached hotplug event.
#
# $1 - "$attribute" (fan1, fan2, ...)
# Return: 0 if the fan is present or presence can't be read, 1 if it is removed
function is_fan_present()
{
	local attribute="$1"
	local status_file="$thermal_path/${attribute}_status"
	local status

	if [ ! -e "$status_file" ]; then
		return 0
	fi
	status=$(< "$status_file")
	if [[ ! "$status" =~ ^[0-9]+$ ]]; then
		return 0
	fi
	[ "$status" -ne 0 ]
}

# Allocate a new fan direction generation for a fan.
# Each presence event gets its own generation, so a debounce started by an
# older event can detect that it was superseded and leave fanX_dir alone.
#
# $1 - "$attribute" (fan1, fan2, ...)
# Return: allocated generation on stdout
function fan_dir_generation_new()
{
	local attribute="$1"
	local gen_file="$hw_management_path/.${attribute}_dir_generation"
	local generation

	(
		/usr/bin/flock -x 9
		generation=0
		if [ -f "$gen_file" ]; then
			generation=$(< "$gen_file")
		fi
		if [[ ! "$generation" =~ ^[0-9]+$ ]]; then
			generation=0
		fi
		generation=$((generation + 1))
		echo "$generation" > "$gen_file"
		echo "$generation"
	) 9>>"$fan_dir_lock_file"
}

# Check whether the caller still owns the last fan direction generation.
#
# $1 - "$attribute" (fan1, fan2, ...)
# $2 - "$generation" obtained from fan_dir_generation_new
# Return: 0 if the generation is still the current one, 1 otherwise
function fan_dir_generation_is_current()
{
	local attribute="$1"
	local generation="$2"
	local gen_file="$hw_management_path/.${attribute}_dir_generation"

	if [ ! -f "$gen_file" ]; then
		return 1
	fi
	[ "$(< "$gen_file")_" == "${generation}_" ]
}

# Store fan direction, unless a newer presence event was registered meanwhile.
#
# $1 - "$attribute" (fan1, fan2, ...)
# $2 - "$fan_direction" (0 - Reverse, 1 - Forward, 2 - unknown)
# $3 - "$generation" obtained from fan_dir_generation_new
# Return: None
function set_fan_dir_attr()
{
	local attribute="$1"
	local fan_direction="$2"
	local generation="$3"

	(
		/usr/bin/flock -x 9
		if fan_dir_generation_is_current "$attribute" "$generation"; then
			echo "$fan_direction" > "$thermal_path/${attribute}_dir"
		else
			print_function_call "$0" "${FUNCNAME[0]}" \
				"$attribute gen:$generation superseded, dir:$fan_direction dropped"
		fi
	) 9>>"$fan_dir_lock_file"
}

# Set fan direction for a single fan
#
# Input parameters:
# 1 - "$attribute" (fan1, fan2, fan3, fan4)
# 2 - "$event" (1 - Present, 0 - Removed)
# Return: None
#
# Example:
# set_fan_direction "fan1" 1 # Set fan1 direction
# set_fan_direction "fan1" 0 # Remove fan1 direction
function set_fan_direction()
{
	local attribute="$1"
	local event="$2"
	local fan_debounce_timer
	local fan_debounce_counter
	local fan_dir
	local fan_dir_old
	local fan_index
	local fan_direction
	local generation
	local __t0 __t1 __elapsed_ms

	__t0=$(date +%s%3N 2>/dev/null || date +%s)
	print_function_call "$0" "${FUNCNAME[0]}" "attr:$attribute evt:$event entering..."
	case $attribute in
	fan*)
		# fanN: N must be a positive integer (1-based); becomes bit (N-1) in fan_dir.
		fan_index=${attribute#fan}
		if [ -z "$fan_index" ] || [[ ! "$fan_index" =~ ^[0-9]+$ ]] || [ "$fan_index" -le 0 ]; then
			return
		fi
		fan_index=$((fan_index - 1))

		# Invalidate a debounce which may still be running for this fan on
		# behalf of a previous event: the last event is the one which decides.
		generation=$(fan_dir_generation_new "$attribute")

		if [ "$event" -eq 0 ]; then
			set_fan_dir_attr "$attribute" 2 "$generation"
			__t1=$(date +%s%3N 2>/dev/null || date +%s)
			__elapsed_ms=$((__t1 - __t0))
			print_function_call "$0" "${FUNCNAME[0]}" \
				"attr:$attribute evt:$event exiting... elapsed_ms:$__elapsed_ms"
			return
		fi
		if [ -f "$config_path/fan_dir_eeprom" ]; then
			return
		fi
		# Check if CPLD fan direction exists
		if [ ! -f "$system_path/fan_dir" ]; then
			print_function_call "$0" "${FUNCNAME[0]}" "./system/fan_dir not found"
			return
		fi
		if [[ "$ui_tree_sku" == "HI117" ]]; then
			return
		fi
		fan_dir=$(< "$system_path/fan_dir")
		fan_debounce_counter=0
		fan_dir_old=-1
		fan_debounce_timer=$fan_debounce_timeout_ms
		while (("$fan_debounce_timer" > 0)) && (("$fan_debounce_counter" < 2))
		do
			if [ "${fan_dir}_" == "${fan_dir_old}_" ];
			then
				fan_debounce_counter=$((fan_debounce_counter + 1))
			else
				fan_dir_old=$fan_dir
				fan_debounce_counter=0
			fi
			fan_debounce_timer=$((fan_debounce_timer - fan_debounce_poll_ms))
			# Sleep duration must track fan_debounce_poll_ms (was hardcoded 0.2).
			sleep "$(awk -v ms="$fan_debounce_poll_ms" 'BEGIN { printf "%.3f", ms / 1000 }')"
			if ! fan_dir_generation_is_current "$attribute" "$generation"; then
				print_function_call "$0" "${FUNCNAME[0]}" \
					"$attribute gen:$generation superseded by a newer event, aborting debounce"
				return
			fi
			fan_dir=$(< "$system_path/fan_dir")
		done

		#  Debounce is not success. Set fan dir as not recognized value "2".
		if (("$fan_debounce_counter" < 2)); then
			fan_direction=2
		else
			# fan_dir is an integer bitfield; one bit per fan direction.
			fan_direction=$(( (fan_dir >> fan_index) & 1 ))
		fi

		# fan_dir bits are not cleared on removal, so a stable bitfield alone
		# does not prove the fan is still in the slot.
		if ! is_fan_present "$attribute"; then
			fan_direction=2
		fi
		print_function_call "$0" "${FUNCNAME[0]}" "$attribute $event. Debounce timer left: $fan_debounce_timer ms, fan_dir: $fan_dir, fan_index: $fan_index, fan_direction: $fan_direction"
		set_fan_dir_attr "$attribute" "$fan_direction" "$generation"
		__t1=$(date +%s%3N 2>/dev/null || date +%s)
		__elapsed_ms=$((__t1 - __t0))
		print_function_call "$0" "${FUNCNAME[0]}" \
			"attr:$attribute evt:$event exiting... elapsed_ms:$__elapsed_ms"
	;;
	*)
		;;
	esac
}

# $1 - force (optional, default 1):
#      1 = re-init fanX_dir for all present fans
#      0 = only initialize fans whose fanX_dir file is missing
function set_fan_direction_for_all_fans()
{
	local max_tachos
	local i
	local status

	print_function_call "$0" "${FUNCNAME[0]}" "Starting..."
	local force="$1"
	if [ -z "$force" ]; then
		force=1
	fi

	if [ ! -f "$config_path/max_tachos" ]; then
		print_function_call "$0" "${FUNCNAME[0]}" "max_tachos file not found - skipping"
		return
	fi

	max_tachos=$(<"$config_path/max_tachos")
	if ! [[ "$max_tachos" =~ ^[0-9]+$ ]]; then
		print_function_call "$0" "${FUNCNAME[0]}" "invalid max_tachos: '$max_tachos' - skipping"
		return
	fi
	print_function_call "$0" "${FUNCNAME[0]}" "max_tachos: $max_tachos"

	for ((i=1; i<="$max_tachos"; i+=1)); do
		if [ -L "${thermal_path}"/fan"${i}"_status ]; then
			# check if forse is not set and fan_dir present - skip
			if [ "$force" -ne 1 ] && [ -f "$thermal_path/fan${i}_dir" ]; then
				print_function_call "$0" "${FUNCNAME[0]}" "fan${i}_dir present and force is not set - skipping"
				continue
			fi
			# check if fan status is set
			status=$(< "${thermal_path}"/fan"${i}"_status)
			print_function_call "$0" "${FUNCNAME[0]}" "fan${i}_status: $status"
			if [ "$status" -eq 1 ]; then
				set_fan_direction "fan${i}" "$status"
			fi
		fi
	done
	print_function_call "$0" "${FUNCNAME[0]}" "Finished"
}

# Normalize PCI BDF to bus:dev.func without domain (03:00.0).
_hw_mgmt_pci_bdf_short()
{
	local pci_id="$1"

	pci_id=$(echo "$pci_id" | tr -d '[:space:]')
	pci_id="${pci_id#0000:}"
	echo "$pci_id"
}

# Chipup callers mix 0-based and 1-based indexes. sxcore uses
# "chipup 0 <pci_path>"; autochipup/hotplug use 1..N. Config files are
# 1-based (asic1_pci_bus_id). Map 0/empty to 1.
_hw_mgmt_normalize_asic_index()
{
	local idx="${1:-1}"

	if [ -z "$idx" ] || [ "$idx" -eq 0 ] 2>/dev/null; then
		echo 1
		return
	fi
	echo "$idx"
}

# Extract a PCI BDF from a chipup argument: BDF, pci-BDF, or sysfs path
# ending in 0000:bb:dd.f (sxcore passes %S/%p).
_hw_mgmt_extract_pci_bdf()
{
	local arg="$1"
	local base

	[ -n "$arg" ] || return 1
	base=$(basename "$arg")
	base="${base#pci-}"
	echo "$base" | grep -E -q '^([0-9A-Fa-f]{4}:)?[0-9A-Fa-f]{2}:[0-9A-Fa-f]{2}\.[0-9A-Fa-f]$' || return 1
	_hw_mgmt_pci_bdf_short "$base"
}

# Resolve mlxreg -d target for ASIC index $1 (0- or 1-based).
# Optional $2: explicit /dev/mst path (tests) or PCI BDF/sysfs path from
# chipup $3. Match /sys/class/mst to config/asicN_pci_bus_id (1-based) so a
# multi-ASIC chipup failure programs the ASIC that failed, not the first
# pciconf0. If no mst node matches, pass the PCI BDF to mlxreg.
get_asic_mlxreg_dev()
{
	local asic_index
	local arg2="$2"
	local pci_id pci_short mst_sysfs mst_devdir mst_name pci_link pci_tail extracted
	local asic_num=1
	local match=""

	asic_index=$(_hw_mgmt_normalize_asic_index "$1")

	if [ -n "$arg2" ]; then
		if extracted=$(_hw_mgmt_extract_pci_bdf "$arg2"); then
			pci_id=$extracted
			pci_short=$extracted
		else
			echo "$arg2"
			return 0
		fi
	fi

	[ -f "$config_path/asic_num" ] && asic_num=$(< "$config_path/asic_num")

	if [ -z "$pci_short" ] && [ -f "$config_path/asic${asic_index}_pci_bus_id" ]; then
		pci_id=$(_hw_mgmt_pci_bdf_short "$(< "$config_path/asic${asic_index}_pci_bus_id")")
		pci_short=$pci_id
	fi

	mst_sysfs="${HW_MGMT_MST_SYSFS:-/sys/class/mst}"
	mst_devdir="${HW_MGMT_MST_DEVDIR:-/dev/mst}"

	if [ -n "$pci_short" ] && [ -d "$mst_sysfs" ]; then
		for mst_name in "$mst_sysfs"/*; do
			[ -e "$mst_name" ] || continue
			pci_link=$(readlink -f "$mst_name/device" 2>/dev/null)
			if [ -z "$pci_link" ] && [ -f "$mst_name/uevent" ]; then
				pci_link=$(sed -n 's/^PCI_SLOT_NAME=//p' "$mst_name/uevent")
			fi
			[ -n "$pci_link" ] || continue
			pci_tail=$(_hw_mgmt_pci_bdf_short "$(basename "$pci_link")")
			if [ "$pci_tail" = "$pci_short" ]; then
				match="$mst_devdir/$(basename "$mst_name")"
				break
			fi
		done
	fi

	if [ -n "$match" ]; then
		echo "$match"
		return 0
	fi

	# mlxreg accepts a PCI BDF when the mst char device is missing.
	if [ -n "$pci_short" ]; then
		echo "$pci_id"
		return 0
	fi

	# Last resort for a single-ASIC system only. Never pick the first
	# pciconf0 when more than one ASIC is present.
	if [ "$asic_num" -eq 1 ]; then
		match=$(find "$mst_devdir" -maxdepth 1 -name '*_pciconf0' 2>/dev/null | head -n 1)
		if [ -n "$match" ]; then
			echo "$match"
			return 0
		fi
	fi

	print_function_call "$0" "${FUNCNAME[0]}" \
		"unresolved asic_index:$1 pci:$pci_short asic_num:$asic_num"
	return 1
}

# True for Spectrum-1 chassis (mlxsw_minimal I2C ASIC). Matches check_system().
is_spc1_system()
{
	local bt product cpu

	[ -f "$board_type_file" ] && bt=$(< "$board_type_file") || bt="Unknown"
	case $bt in
	VMOD0001|VMOD0002|VMOD0003|VMOD0004|VMOD0009|VMOD0014)
		return 0
		;;
	esac

	[ -f "$pn_file" ] && product=$(< "$pn_file") || product=""
	case $product in
	MSN27002|MSB78002|MSN24102|MSN274*|MSN21*|MSN24*|MSN27*|MSB*|MSX*|MSN201*|SN2201*)
		return 0
		;;
	esac

	if [ -f "$config_path/cpu_type" ] && \
	   grep -q "Mellanox Technologies" /sys/devices/virtual/dmi/id/chassis_vendor 2>/dev/null; then
		cpu=$(< "$config_path/cpu_type")
		case $cpu in
		"$IVB_CPU"|"$RNG_CPU")
			return 0
			;;
		esac
	fi
	return 1
}

# Read a mlxreg-io reset_* attribute from $system_path or the hwmon source.
# Chipup can race regio udev linking into $system_path.
_hw_mgmt_reset_attr_is_set()
{
	local name="$1"
	local f

	if [ -e "$system_path/$name" ] && \
	   [ "$(cat "$system_path/$name" 2>/dev/null)" = "1" ]; then
		return 0
	fi

	for f in /sys/devices/platform/mlxplat/mlxreg-io/hwmon/hwmon*/"$name"; do
		[ -e "$f" ] || continue
		if [ "$(cat "$f" 2>/dev/null)" = "1" ]; then
			return 0
		fi
	done
	return 1
}

# Cold power-cycle: recovery is another reboot, not MFSC PWM.
# Warm reboot: software reset (Linux reboot/kexec), COMEX/CPU reset, or
# reset_platform. SPC1 ASIC-fan systems (MSN2700B, MSN2100, MSN2410) latch
# reset_sw_reset for reboot and kexec; they do not expose reset_from_comex
# or reset_platform.
is_spc1_warm_reboot()
{
	local cold

	is_spc1_system || return 1

	for cold in reset_aux_pwr_or_ref reset_aux_pwr_or_fu \
		    reset_aux_pwr_or_reload reset_long_pb reset_long_pwr_pb \
		    reset_ac_pwr_fail; do
		if _hw_mgmt_reset_attr_is_set "$cold"; then
			return 1
		fi
	done

	_hw_mgmt_reset_attr_is_set reset_sw_reset && return 0
	_hw_mgmt_reset_attr_is_set reset_from_comex && return 0
	_hw_mgmt_reset_attr_is_set reset_platform && return 0
	return 1
}

# Write PWM via mlxreg MFSC (direct ASIC register access).
# Same command as thermal write_pwm_mlxreg(): mlxreg -d DEV --reg_name MFSC
# --indexes pwm=0x0 --set pwm_duty_cycle=<hex>.
# Confirm with a finite "y" stream. Unbounded "yes |" hits SIGPIPE when mlxreg
# closes stdin and logs "yes: standard output: Broken pipe".
# $1: ASIC index (0- or 1-based; 0 means first ASIC)
# $2: PWM duty cycle 0-255 (decimal or 0xNN). 255/0xff is 100%.
#     Scale matches sysfs pwm1 and MFSC, not thermal-control percent 0-100.
# $3: optional mlxreg device, PCI BDF, or sxcore PCI sysfs path
write_pwm_mlxreg()
{
	local asic_index
	local pwm_in="$2"
	local explicit_dev="$3"
	local mt_dev=""
	local mlxreg_rc=0
	local pwm_dec pwm_hex
	local mst_devdir="${HW_MGMT_MST_DEVDIR:-/dev/mst}"

	asic_index=$(_hw_mgmt_normalize_asic_index "$1")
	print_function_call "$0" "${FUNCNAME[0]}" \
		"asic:$asic_index pwm:$pwm_in dev:$explicit_dev"

	if [[ "$pwm_in" =~ ^0[xX][0-9A-Fa-f]+$ ]]; then
		pwm_dec=$((pwm_in))
	elif [[ "$pwm_in" =~ ^[0-9]+$ ]]; then
		pwm_dec=$((10#$pwm_in))
	else
		log_err "Invalid PWM duty cycle for mlxreg write: '$pwm_in'."
		return 1
	fi

	if [ "$pwm_dec" -lt 0 ] || [ "$pwm_dec" -gt 255 ]; then
		log_err "PWM duty cycle out of range (0-255) for mlxreg write: $pwm_in."
		return 1
	fi
	pwm_hex=$(printf "0x%x" "$pwm_dec")

	if ! command -v mlxreg >/dev/null 2>&1; then
		log_err "mlxreg is not available; cannot set PWM."
		return 1
	fi

	if [ -z "$explicit_dev" ] && [ ! -d "$mst_devdir" ] && \
	   [ -z "${HW_MGMT_MST_DEVDIR:-}" ] && command -v mst >/dev/null 2>&1; then
		mst start >/dev/null 2>&1
		sleep 2
	fi

	mt_dev=$(get_asic_mlxreg_dev "$1" "$explicit_dev")
	if [ -z "$mt_dev" ]; then
		log_err "ASIC $asic_index mst/PCI device is not available; cannot set PWM."
		return 1
	fi

	# check if mlxreg is available
	if ! command -v mlxreg >/dev/null 2>&1; then
		log_err "mlxreg is not available; cannot set PWM."
		return 1
	fi

	# mlxreg prompts for confirmation. Do not use unbounded "yes":
	# mlxreg closes stdin after the first answer and "yes" logs Broken pipe.
	print_function_call "$0" "${FUNCNAME[0]}" "Setting PWM via mlxreg (asic=$asic_index dev=$mt_dev pwm=$pwm_hex)."
	if command -v timeout >/dev/null 2>&1; then
		printf 'y\ny\ny\n' | timeout 5 mlxreg -d "$mt_dev" --reg_name MFSC \
			--indexes pwm=0x0 --set pwm_duty_cycle="$pwm_hex" >/dev/null 2>&1
		mlxreg_rc=$?
	else
		printf 'y\ny\ny\n' | mlxreg -d "$mt_dev" --reg_name MFSC \
			--indexes pwm=0x0 --set pwm_duty_cycle="$pwm_hex" >/dev/null 2>&1
		mlxreg_rc=$?
	fi
	if [ "$mlxreg_rc" -ne 0 ]; then
		log_info "Can't set PWM via mlxreg (asic=$asic_index dev=$mt_dev pwm=$pwm_hex rc=$mlxreg_rc)."
		print_function_call "$0" "${FUNCNAME[0]}" "Can't set PWM via mlxreg (asic=$asic_index dev=$mt_dev pwm=$pwm_hex rc=$mlxreg_rc)."
		return 1
	fi

	log_info "Set PWM via mlxreg successfully (asic=$asic_index dev=$mt_dev pwm=$pwm_hex)."
	print_function_call "$0" "${FUNCNAME[0]}" "Set PWM via mlxreg (asic=$asic_index dev=$mt_dev pwm=$pwm_hex)."
	return 0
}

# Set ASIC PWM speed for ASIC controlled systems
# If PWM controlled by ASIC - set it with mlxreg tool. 
# If PWM controlled by CPLD - do nothing
# $1 - ASIC index
# $2 - PWM speed (0-255)
set_asic_pwm_speed_safe()
{
	local asic_index="$1"
	local pwm_speed="$2"
	print_function_call "$0" "${FUNCNAME[0]}" "asic:$asic_index"
	
	# check if PWM controlled by ASIC.
	# if config/cooling_name == "mlxsw" then PWM controlled by ASIC
	[ -f "$config_path/cooling_name" ] || return 0
	local cooling_name=$(< "$config_path/cooling_name")
	if [ "$cooling_name" == "mlxsw" ]; then
		# PWM controlled by ASIC
		print_function_call "$0" "${FUNCNAME[0]}" "PWM controlled by ASIC, set pwm to $pwm_speed via mlxreg"
		write_pwm_mlxreg "$asic_index" "$pwm_speed"
		return_code=$?
		if [ $return_code -ne 0 ]; then
			print_function_call "$0" "${FUNCNAME[0]}" "Can't set PWM via mlxreg (asic=$asic_index pwm=$pwm_speed)."
			log_info "Can't set PWM via mlxreg (asic=$asic_index pwm=$pwm_speed)."
			return 1
		fi
	fi
	return 0
}

# After mlxsw_minimal chipup has failed, thermal/asic and thermal/pwm1 are
# not created (SPC1 PWM comes from ASIC hwmon). Thermal control never
# latches emergency and never calls write_pwm_mlxreg(), so ASIC PWM stays
# at the HW default (~60%). Program MFSC via mlxreg for the failed ASIC.
# Scope: SPC1 after a warm (software/COMEX/CPU) reboot only. Cold reboot
# recovery is another reboot; other platforms must not get these writes.
# Do not skip on pwm_control and do not use the sysfs PWM path.
# $1: ASIC index from chipup (0- or 1-based; 0 means first ASIC)
# $2: optional mlxreg device, PCI BDF, or sxcore PCI sysfs path
set_asic_pwm_full_speed_on_chipup_fail()
{
	local explicit_dev="$2"

	if ! is_spc1_warm_reboot; then
		log_info "Skip PWM fallback after chipup failure: not SPC1 warm reboot."
		return 1
	fi

	print_function_call "$0" "${FUNCNAME[0]}" \
		"asic:$(_hw_mgmt_normalize_asic_index "$1") dev:$explicit_dev"
	write_pwm_mlxreg "$1" 0xff "$explicit_dev"
}
