#!/bin/bash
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2025-2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause

# Source hw-management-helpers.sh if available (optional for BMC).
if [ -f hw-management-helpers.sh ]; then
	source hw-management-helpers.sh
elif [ -f /usr/bin/hw-management-helpers.sh ]; then
	source /usr/bin/hw-management-helpers.sh
fi

# Provide fallback log_info function if not available (for BMC compatibility).
if ! type log_info >/dev/null 2>&1; then
	log_info()
	{
		logger -t hw-management -p user.info "$1"
	}
fi

# Provide default config_path if not defined (for BMC compatibility).
if [ -z "$config_path" ]; then
	config_path="/var/run/hw-management/config"
fi

# Default configuration constants.
STORE_OFFSET=0x17
PAGE=0x00
CLEAR_FAULT=0x03
WRITE_PROTECT=0x10
WP_VAL=0x63
DPC_MODEL_ID=0xba
DPC_REVISION_ID=0xbb
DPC_MODEL_ID_PAGE=1
DPC_REVISION_ID_PAGE=1
MFR_CRC_NORMAL_CODE=0xab
MFR_CRC_MULTI_CONFIG=0xad
PAGE2_MAX_REG=0x1e

# Global variables.
CRC_READ[0]=0x0
CRC_READ[1]=0x0
CRC_EXP[0]=""
CRC_EXP[1]=""
WP_ORIG=""
had_unsaved=0
# Registers written but not yet stored (a failed or interrupted STORE_USER) leave a marker
# here, so a retry stores them even when every register already matches.
UNSAVED_DIR="${DPC_UNSAVED_DIR:-/var/lib/hw-management/dpc-unsaved}"

# Error handling function.
error_exit()
{
	log_info "ERROR: $1"
	exit 1
}

# Help function.
show_help()
{
	echo "Usage: $0 <i2c_bus> <device_name> <hid> [csv_file] [crc_file] [config_file]"
	echo ""
	echo "Voltage Regulator Device Flashing Utility"
	echo ""
	echo "DESCRIPTION:"
	echo "  This script validates and flashes voltage regulator devices via I2C."
	echo "  It compares register values from CSV input with device registers"
	echo "  and updates mismatched values. Includes CRC validation and"
	echo "  revision checking for safe operation."
	echo ""
	echo "PARAMETERS:"
	echo "  i2c_bus        I2C bus number (e.g., 0, 1, 2) - MANDATORY"
	echo "  device_name    Device name (e.g., mp2888, mp2974, xdpe152, xdpe122) - MANDATORY"
	echo "  hid            Hardware ID (hid180, hi180/HI180) or 0 for manual files - MANDATORY"
	echo "  csv_file       CSV file containing register configuration data - OPTIONAL"
	echo "                 Format: device_addr,cmd_code,wr,p0_name,p0_byte,p0_val,..."
	echo "  crc_file       File containing expected CRC checksum values - OPTIONAL"
	echo "                 Format: line with third word as CRC value"
	echo "  config_file    Configuration file with device-specific constants - OPTIONAL"
	echo "                 If not provided, default values are used"
	echo ""
	echo "AUTO-DISCOVERY:"
	echo "  If csv_file, crc_file, or config_file are not provided and HID is not 0,"
	echo "  the script will automatically search for them in /var/run/hw-management/firmware/<hid>/"
	echo "  with the following naming convention:"
	echo "    \${device_name}\${i2c_bus}_csv_file"
	echo "    \${device_name}\${i2c_bus}_crc_file"
	echo "    \${device_name}\${i2c_bus}_config_file"
	echo "  When HID is 0, all files must be provided manually."
	echo ""
	echo "OPTIONS:"
	echo "  -h, --help     Display this help message and exit"
	echo ""
	echo "EXAMPLES:"
	echo "  $0 1 mp2888 hid180"
	echo "  $0 1 mp2888 hid180 config.csv"
	echo "  $0 1 mp2888 hid180 config.csv crc.txt"
	echo "  $0 1 mp2888 hid180 config.csv crc.txt device_config.conf"
	echo "  $0 1 mp2888 0 config.csv crc.txt device_config.conf"
	echo "  $0 -h"
	echo ""
	echo "CSV FILE FORMAT:"
	echo "  Header line followed by data lines with comma-separated values:"
	echo "  device_addr,cmd_code,wr,p0_name,p0_byte,p0_val,p1_name,p1_byte,p1_val,p2_name,p2_byte,p2_val"
	echo "  Optional p4_name,p4_byte,p4_val follow when the header labels them Page4."
	echo ""
	echo "CONFIG FILE FORMAT:"
	echo "  KEY=value lines (no shell execution); optional 'export' prefix:"
	echo "  STORE_OFFSET=0x17"
	echo "  WP_VAL=0x63"
	echo "  DPC_MODEL_ID=0xba"
	echo "  # ... other constants"
	echo ""
	echo "EXIT CODES:"
	echo "  0  Success - Device flashed or no changes needed"
	echo "  1  Error - Invalid input, device error, or validation failed"
	echo ""
	echo "AUTHOR:"
	echo "  NVIDIA CORPORATION & AFFILIATES"
}

# Auto-discover files in firmware directory.
discover_files()
{
	local i2c_bus="$1"
	local device_name="$2"
	local hid="$3"
	local firmware_dir="/var/run/hw-management/firmware/$hid"

	# Auto-discover CSV file if not provided.
	if [[ -z "$CSV_FILE" ]]; then
		local csv_pattern="${device_name}${i2c_bus}_csv_file"
		if [[ -f "$firmware_dir/$csv_pattern" ]]; then
			CSV_FILE="$firmware_dir/$csv_pattern"
			log_info "Auto-discovered CSV file: $CSV_FILE"
		else
			error_exit "CSV file not provided and auto-discovery failed: $firmware_dir/$csv_pattern"
		fi
	fi

	# Auto-discover CRC file if not provided.
	if [[ -z "$CRC_FILE" ]]; then
		local crc_pattern="${device_name}${i2c_bus}_crc_file"
		if [[ -f "$firmware_dir/$crc_pattern" ]]; then
			CRC_FILE="$firmware_dir/$crc_pattern"
			log_info "Auto-discovered CRC file: $CRC_FILE"
		else
			log_info "CRC file not provided and auto-discovery failed: $firmware_dir/$crc_pattern"
			log_info "CRC validation will be skipped"
		fi
	fi

	# Auto-discover config file if not provided.
	if [[ -z "$CONFIG_FILE" ]]; then
		local config_pattern="${device_name}${i2c_bus}_config_file"
		if [[ -f "$firmware_dir/$config_pattern" ]]; then
			CONFIG_FILE="$firmware_dir/$config_pattern"
			log_info "Auto-discovered config file: $CONFIG_FILE"
		else
			log_info "Config file not provided and auto-discovery failed: $firmware_dir/$config_pattern"
			log_info "Using default configuration values"
		fi
	fi
}

# Parse KEY=value from device config (never source — avoids arbitrary code execution).
conf_parse_value()
{
	local key="$1"
	local file="$2"
	local line val

	line=$(grep -E "^[[:space:]]*(export[[:space:]]+)?${key}=" "$file" 2>/dev/null | tail -1)
	[[ -n "$line" ]] || return 1
	line="${line#"${line%%[![:space:]]*}"}"
	line="${line%"${line##*[![:space:]]}"}"
	line="${line#export }"
	val="${line#*=}"
	val="${val//$'\r'/}"
	val="${val#"${val%%[![:space:]]*}"}"
	val="${val%"${val##*[![:space:]]}"}"
	val="${val#\"}"
	val="${val%\"}"
	val="${val#\'}"
	val="${val%\'}"
	echo "$val"
}

load_config()
{
	local config_file="$1"
	local key val

	if [[ -z "$config_file" ]] || [[ ! -f "$config_file" ]]; then
		log_info "Using default configuration values"
		return 0
	fi

	log_info "Loading configuration from: $config_file"
	for key in STORE_OFFSET PAGE CLEAR_FAULT WRITE_PROTECT WP_VAL DPC_MODEL_ID \
		DPC_REVISION_ID DPC_MODEL_ID_PAGE DPC_REVISION_ID_PAGE \
		MFR_CRC_NORMAL_CODE MFR_CRC_MULTI_CONFIG PAGE2_MAX_REG; do
		val=$(conf_parse_value "$key" "$config_file") || continue
		case "$key" in
			PAGE|DPC_MODEL_ID_PAGE|DPC_REVISION_ID_PAGE|PAGE2_MAX_REG)
				if [[ ! "$val" =~ ^0x[0-9a-fA-F]+$ ]] && [[ ! "$val" =~ ^[0-9]+$ ]]; then
					log_info "Warning: invalid $key in config ($val), using default"
					continue
				fi
				;;
			*)
				if [[ ! "$val" =~ ^0x[0-9a-fA-F]+$ ]]; then
					log_info "Warning: invalid $key in config ($val), using default"
					continue
				fi
				;;
		esac
		printf -v "$key" '%s' "$val"
	done
}

_validate_i2c_hex_addr()
{
	[[ "$1" =~ ^0x[0-9a-fA-F]{2}$ ]]
}

_validate_i2c_hex_reg()
{
	[[ "$1" =~ ^0x[0-9a-fA-F]{1,4}$ ]]
}

_validate_i2c_page_num()
{
	[[ "$1" =~ ^[0124]$ ]]
}

# Pages to program. The 4th column group is written only when the header
# labels it Page4 (MP29816); any other label (e.g. MP2845D Page3) is ignored.
csv_pages()
{
	local hdr
	hdr=$(head -n1 "$CSV_FILE" | cut -d ',' -f13 | tr -d '\r')

	if [[ "${hdr,,}" == page4.* ]]; then
		echo "0 1 2 4"
		return
	fi
	if [[ -n "$hdr" ]]; then
		log_info "Ignoring unsupported CSV column group '$hdr'"
	fi
	echo "0 1 2"
}

# CSV pN_byte must be exactly 1 (byte) or 2 (word); anything else is an error.
_validate_i2c_byte_width()
{
	[[ "$1" == "1" || "$1" == "2" ]]
}

# Trim/lowercase a CSV hex cell; succeed only if the entire cell is 0x + 1..4
# hex digits (do not silently truncate trailing junk like 0x1234junk).
# Prints the normalized value on stdout.
_csv_hex_val_normalize()
{
	local raw="$1"
	raw="${raw//$'\r'/}"
	raw="${raw#"${raw%%[![:space:]]*}"}"
	raw="${raw%"${raw##*[![:space:]]}"}"
	raw="${raw,,}"
	if [[ ! "$raw" =~ ^0x[0-9a-f]{1,4}$ ]]; then
		return 1
	fi
	printf '%s' "$raw"
}

# Input validation function.
validate_inputs()
{
	# Check for help option.
	if [[ "$1" == "-h" ]] || [[ "$1" == "--help" ]]; then
		show_help
		exit 0
	fi

	# Check minimum required parameters.
	if [[ $# -lt 3 ]]; then
		echo "Error: Missing required parameters"
		echo ""
		show_help
		exit 1
	fi

	# Check maximum parameters.
	if [[ $# -gt 6 ]]; then
		echo "Error: Too many parameters"
		echo ""
		show_help
		exit 1
	fi

	I2C_BUS="$1"
	DEVICE_NAME="$2"
	HID="$3"
	CSV_FILE="$4"
	CRC_FILE="$5"
	CONFIG_FILE="$6"

	# Validate I2C bus exists.
	if [[ ! -d "${DPC_I2C_DEV_DIR:-/sys/class/i2c-dev}/i2c-$I2C_BUS" ]]; then
		error_exit "I2C bus not found: $I2C_BUS"
	fi

	# Validate device name format.
	if [[ ! "$DEVICE_NAME" =~ ^[a-zA-Z0-9]+$ ]]; then
		error_exit "Invalid device name format: $DEVICE_NAME"
	fi

	# Normalize HID: JSON / update-all use HI180|hi180; firmware paths use hid180.
	# Allow "0" for fully manual file specification.
	if [[ "$HID" != "0" ]]; then
		HID=$(echo "$HID" | tr '[:upper:]' '[:lower:]')
		if [[ "$HID" =~ ^hid[0-9]{3}$ ]]; then
			:
		elif [[ "$HID" =~ ^hi[0-9]{3}$ ]]; then
			HID="hid${HID#hi}"
		else
			error_exit "Invalid HID format: $3 (expected hidXXX, hiXXX/HIXXX, or 0 for manual files)"
		fi
	fi

	# Auto-discover missing files (skip if HID is "0").
	if [[ "$HID" != "0" ]]; then
		discover_files "$I2C_BUS" "$DEVICE_NAME" "$HID"
	fi

	# Validate input files exist.
	if [[ ! -f "$CSV_FILE" ]]; then
		error_exit "CSV file not found: $CSV_FILE"
	fi

	# Check if CRC file is provided and not empty.
	if [[ -n "$CRC_FILE" ]]; then
		if [[ ! -f "$CRC_FILE" ]]; then
			error_exit "CRC file not found: $CRC_FILE"
		fi
		# Check if file is empty (size is 0) or has no valid lines with content.
		if [[ ! -s "$CRC_FILE" ]] || [[ $(grep -c '[^[:space:]]' "$CRC_FILE" 2>/dev/null || echo 0) -eq 0 ]]; then
			log_info "CRC file is empty, CRC validation will be skipped"
			CRC_FILE=""  # Clear to indicate skip
		fi
	fi

	# Validate CSV file format (check if it has at least 2 lines).
	if [[ $(wc -l < "$CSV_FILE") -lt 2 ]]; then
		error_exit "CSV file appears to be empty or malformed"
	fi

	log_info "Input validation passed"
}

# Run i2c tools without eval (argv only). Callers always expect exit 0.
i2c_cmd()
{
	"$@"
	local exit_code=$?

	if [[ $exit_code -ne 0 ]]; then
		log_info "Warning: i2c command failed: $* (exit code: $exit_code)"
		return $exit_code
	fi

	return 0
}

get_device_address()
{
	local dev_addr
	dev_addr=$(head -n2 "$CSV_FILE" | tail -1 | cut -d ',' -f1)

	# Validate device address format.
	if [[ ! "$dev_addr" =~ ^0x[0-9a-fA-F]{2}$ ]]; then
		error_exit "Invalid device address format: $dev_addr"
	fi

	echo "$dev_addr"
}

store_user()
{
	log_info "Storing user settings..."

	# Remove write protect from page 0.
	i2c_cmd i2cset -y -f "$I2C_BUS" "$dev_addr" "$PAGE" "0x00" || return 1
	sleep 0.1
	i2c_cmd i2cset -f -y "$I2C_BUS" "$dev_addr" "$WRITE_PROTECT" "$WP_VAL" bp || return 1

	# Clear fault and store user from page 1.
	i2c_cmd i2cset -y -f "$I2C_BUS" "$dev_addr" "$PAGE" "0x01" || return 1
	sleep 1
	i2c_cmd i2cset -y -f "$I2C_BUS" "$dev_addr" "$CLEAR_FAULT" "0x00" || return 1
	i2c_cmd i2cset -y -f "$I2C_BUS" "$dev_addr" "$STORE_OFFSET" || return 1
	sleep 0.1

	log_info "User settings stored successfully"
}

read_crc_from_device()
{
	log_info "Reading CRC from device..."

	# Read CRC from 0xAB (MFR_CRC_NORMAL_CODE) and 0xAD (MFR_CRC_MULTI_CONFIG) from page 1.
	i2c_cmd i2cset -y -f "$I2C_BUS" "$dev_addr" "$PAGE" "0x01" || return 1

	CRC_READ[0]=$(i2cget -y -f "$I2C_BUS" "$dev_addr" "$MFR_CRC_NORMAL_CODE" w 2>/dev/null)
	CRC_READ[1]=$(i2cget -y -f "$I2C_BUS" "$dev_addr" "$MFR_CRC_MULTI_CONFIG" w 2>/dev/null)

	log_info "CRC read - Normal: ${CRC_READ[0]}, Multi: ${CRC_READ[1]}"
}

get_model()
{
	i2c_cmd i2cset -y -f "$I2C_BUS" "$dev_addr" "$PAGE" "$DPC_MODEL_ID_PAGE" || return 1
	i2cget -y -f "$I2C_BUS" "$dev_addr" "$DPC_MODEL_ID" w
}

get_revision()
{
	i2c_cmd i2cset -y -f "$I2C_BUS" "$dev_addr" "$PAGE" "$DPC_REVISION_ID_PAGE" || return 1
	i2cget -y -f "$I2C_BUS" "$dev_addr" "$DPC_REVISION_ID" w
}

parse_crc_file()
{
	local file="$1"
	local i=0

	log_info "Parsing CRC file: $file"

	while read -r line; do
		# Skip empty lines.
		[[ -z "$line" ]] && continue

		# Extract the third word (CRC value).
		crc_val=$(echo "$line" | awk '{print $3}')

		if [[ -z "$crc_val" ]]; then
			log_info "Warning: Empty CRC value in line: $line"
			continue
		fi

		CRC_EXP[$i]="$crc_val"
		((i++))
	done < "$file"

	log_info "Parsed CRC values - Normal: ${CRC_EXP[0]}, Multi: ${CRC_EXP[1]}"
}

# Compare 0x-prefixed hex words numerically (not lexicographically).
hex_word_to_int()
{
	local h="${1,,}"
	h="${h#0x}"
	[[ "$h" =~ ^[0-9a-f]+$ ]] || return 1
	echo $((16#$h))
}

# Config page / PAGE2_MAX_REG may be decimal or 0x-hex; do not treat decimal as hex.
cfg_to_int()
{
	local v="${1,,}"
	if [[ "$v" =~ ^0x[0-9a-f]+$ ]]; then
		echo $((16#${v#0x}))
	elif [[ "$v" =~ ^[0-9]+$ ]]; then
		echo $((10#$v))
	else
		return 1
	fi
}

validate_revisions()
{
	log_info "Validating device revisions..."

	local model
	local revision
	local rev_page

	model=$(get_model) || error_exit "Failed to get model"
	revision=$(get_revision) || error_exit "Failed to get revision"
	rev_page="$(cfg_to_int "$DPC_REVISION_ID_PAGE")" || error_exit "Invalid DPC_REVISION_ID_PAGE '$DPC_REVISION_ID_PAGE'"

	log_info "Device model: $model, revision: $revision"

	# Process substitution (not a pipe) so return exits this function, not a subshell.
	# Vendor CSVs may carry columns past page 2 (e.g. MP29816 Page4); collect
	# them in 'extra' so they do not end up appended to p2_val.
	# Own names for the CSV columns: dev_addr is the global device address.
	while IFS=, read -r _ cmd_code _ \
		p0_name p0_byte p0_val \
		p1_name p1_byte p1_val \
		p2_name p2_byte p2_val extra
	do
		for page in 0 1 2; do
			local name_var="p${page}_name"
			local byte_var="p${page}_byte"
			local val_var="p${page}_val"
			local name="${!name_var}"
			local byte="${!byte_var}"
			local val="${!val_var}"

			# Skip if no command name (empty page).
			if [[ -z "$name" ]]; then
				continue
			fi

			cmd_code=$(echo "$cmd_code" | tr '[:upper:]' '[:lower:]')

			if (( page == rev_page )) && [[ "$cmd_code" == "$DPC_REVISION_ID" ]]; then
				local rev_n val_n
				val="$(_csv_hex_val_normalize "$val")" || {
					log_info "Invalid package revision CSV value (must be 0x + 1..4 hex digits): '$val'"
					return 1
				}
				rev_n="$(hex_word_to_int "$revision")" || return 1
				val_n="$(hex_word_to_int "$val")" || return 1
				if (( rev_n < val_n )); then
					log_info "Device revision $revision ($rev_n) is less than package revision $val ($val_n)"
					return 1
				else
					log_info "Device revision $revision ($rev_n), package revision $val ($val_n) - OK"
					return 0
				fi
			fi
		done
	done < <(tail -n +2 "$CSV_FILE")

	log_info "Revision validation completed"
}

validate_crc()
{
	log_info "Validating CRC values..."

	# Get CRC from input file.
	parse_crc_file "$CRC_FILE"

	# Normalize CRC values.
	CRC_EXP[0]=$(echo "0x${CRC_EXP[0]}" | tr '[:upper:]' '[:lower:]')
	CRC_EXP[1]=$(echo "0x${CRC_EXP[1]}" | tr '[:upper:]' '[:lower:]')

	# Remove carriage return (BusyBox compatible).
	CRC_EXP[0]=$(echo "${CRC_EXP[0]}" | tr -d '\r')
	CRC_EXP[1]=$(echo "${CRC_EXP[1]}" | tr -d '\r')

	# Get CRC from device.
	store_user || error_exit "Failed to store user settings"
	# This store also covers registers an earlier run wrote and did not store.
	if [[ "$had_unsaved" -eq 1 ]]; then
		clear_unsaved
		had_unsaved=0
	fi
	read_crc_from_device || error_exit "Failed to read CRC from device"

	sleep 0.1

	local crc_names=("normal" "multi")
	local mismatch_found=false

	for i in 0 1; do
		if [[ "${CRC_EXP[$i]}" != "${CRC_READ[$i]}" ]]; then
			log_info "CRC mismatch - ${crc_names[$i]}: actual ${CRC_READ[$i]}, expected ${CRC_EXP[$i]}"
			mismatch_found=true
		else
			log_info "CRC match - ${crc_names[$i]}: ${CRC_READ[$i]}"
		fi
	done

	if [[ "$mismatch_found" == "true" ]]; then
		log_info "CRC validation failed"
		return 1
	else
		log_info "CRC validation passed"
		return 0
	fi
}

compare_and_flash_device()
{
	log_info "Starting device comparison and flashing..."

	local fix_count=0
	local temp_file
	local err_file
	temp_file=$(mktemp) || {
		log_info "Failed to create temp file for fix ledger (mktemp)"
		return 1
	}
	err_file=$(mktemp) || {
		log_info "Failed to create temp file for error ledger (mktemp)"
		rm -f "$temp_file"
		return 1
	}

	local page2_max
	page2_max="$(cfg_to_int "$PAGE2_MAX_REG")" || {
		log_info "Invalid PAGE2_MAX_REG '$PAGE2_MAX_REG'"
		rm -f "$temp_file" "$err_file"
		return 1
	}

	local pages
	pages="$(csv_pages)"

	# Skip header, process each line. Columns past page 4 go to 'extra'.
	tail -n +2 "$CSV_FILE" | while IFS=, read -r dev_addr cmd_code wr \
		p0_name p0_byte p0_val \
		p1_name p1_byte p1_val \
		p2_name p2_byte p2_val \
		p4_name p4_byte p4_val extra
	do
		for page in $pages; do
			local name_var="p${page}_name"
			local byte_var="p${page}_byte"
			local val_var="p${page}_val"
			local name="${!name_var}"
			local byte="${!byte_var}"
			local val="${!val_var}"

			# Skip if no command name (empty page).
			if [[ -z "$name" ]]; then
				continue
			fi

			# Require exact 0x + 1..4 hex digits (no cut of trailing junk).
			local raw_val="$val"
			if ! val="$(_csv_hex_val_normalize "$val")"; then
				log_info "Invalid CSV value '$raw_val' for $dev_addr $cmd_code page $page name $name (must be 0x + 1..4 hex digits)"
				echo "1" >> "$err_file"
				continue
			fi
			if ! _validate_i2c_byte_width "$byte"; then
				log_info "Invalid CSV byte width '$byte' for $dev_addr $cmd_code page $page name $name (must be 1 or 2)"
				echo "1" >> "$err_file"
				continue
			fi

			# Set page.
			if ! _validate_i2c_page_num "$page"; then
				log_info "Skipping invalid page number '$page' for $dev_addr $cmd_code name $name"
				echo "1" >> "$err_file"
				continue
			fi
			if ! _validate_i2c_hex_addr "$dev_addr"; then
				log_info "Skipping invalid I2C addr '$dev_addr' cmd $cmd_code page $page name $name"
				echo "1" >> "$err_file"
				continue
			fi
			if ! _validate_i2c_hex_reg "$cmd_code"; then
				log_info "Skipping invalid cmd_code '$cmd_code' at $dev_addr page $page name $name"
				echo "1" >> "$err_file"
				continue
			fi
			if ! i2c_cmd i2cset -y -f "$I2C_BUS" "$dev_addr" "$PAGE" "$page"; then
				log_info "Failed to select page $page before read at $dev_addr $cmd_code name $name"
				echo "1" >> "$err_file"
				continue
			fi

			# Read value.
			local read_val
			local read_rc=0
			if [[ "$byte" == "2" ]]; then
				read_val=$(i2cget -y -f "$I2C_BUS" "$dev_addr" "$cmd_code" w 2>/dev/null) || read_rc=$?
			elif [[ "$byte" == "1" ]]; then
				read_val=$(i2cget -y -f "$I2C_BUS" "$dev_addr" "$cmd_code" 2>/dev/null) || read_rc=$?
			else
				# Unreachable after _validate_i2c_byte_width; keep as safety net.
				log_info "Invalid CSV byte width '$byte' for $dev_addr $cmd_code page $page name $name (must be 1 or 2)"
				echo "1" >> "$err_file"
				continue
			fi
			if [[ $read_rc -ne 0 || -z "$read_val" ]]; then
				log_info "Failed to read $dev_addr $cmd_code page $page name $name (i2cget rc=$read_rc)"
				echo "1" >> "$err_file"
				continue
			fi

			# Compare values.
			if [[ "$read_val" != "$val" ]]; then
				# Skip WRITE_PROTECT (0x10) and page-2 regs above PAGE2_MAX_REG.
				# MP2975: 0x10 is WP only on page 0; page 1/2 of 0x10
				# (MFR_PROTECT_DELAY_TIME / MFR_PIN_*) must still be written.
				# Other MPS: keep the original skip of 0x10 on every page.
				# Failed reads are never treated as a skip.
				local skip_wp=0 skip_p2=0
				if (( 16#${cmd_code#0x} == 16#${WRITE_PROTECT#0x} )); then
					if [[ "${DEVICE_NAME,,}" != "mp2975" || "$page" == "0" ]]; then
						skip_wp=1
					fi
				fi
				if [[ "$page" == "2" ]] && (( 16#${cmd_code#0x} > page2_max )); then
					skip_p2=1
				fi
				if [[ $skip_wp -eq 1 || $skip_p2 -eq 1 ]]; then
					log_info "Mismatch on exempt register $cmd_code page $page name $name: read $read_val, expected $val (not fixing)"
					continue
				fi

				log_info "Mismatch at bus $I2C_BUS $dev_addr $cmd_code page $page name $name: read $read_val, expected $val"

				# Set page and fix mismatch.
				if ! i2c_cmd i2cset -y -f "$I2C_BUS" "$dev_addr" "$PAGE" "$page"; then
					log_info "Failed to select page $page for $dev_addr $cmd_code name $name"
					echo "1" >> "$err_file"
					continue
				fi

				local new_val
				if [[ "$byte" == "2" ]]; then
					if ! i2c_cmd i2cset -y -f "$I2C_BUS" "$dev_addr" "$cmd_code" "$val" w; then
						log_info "Failed to write $val (word) to $dev_addr $cmd_code page $page name $name"
						echo "1" >> "$err_file"
						continue
					fi
					new_val=$(i2cget -y -f "$I2C_BUS" "$dev_addr" "$cmd_code" w 2>/dev/null)
				elif [[ "$byte" == "1" ]]; then
					if ! i2c_cmd i2cset -y -f "$I2C_BUS" "$dev_addr" "$cmd_code" "$val"; then
						log_info "Failed to write $val to $dev_addr $cmd_code page $page name $name"
						echo "1" >> "$err_file"
						continue
					fi
					new_val=$(i2cget -y -f "$I2C_BUS" "$dev_addr" "$cmd_code" 2>/dev/null)
				else
					log_info "Invalid CSV byte width '$byte' for $dev_addr $cmd_code page $page name $name (must be 1 or 2)"
					echo "1" >> "$err_file"
					continue
				fi

				if [[ "$new_val" != "$val" ]]; then
					log_info "Failed to fix at bus $I2C_BUS $dev_addr $cmd_code page $page name $name: read $new_val, expected $val"
					echo "1" >> "$err_file"
				else
					echo "1" >> "$temp_file"
					log_info "Successfully fixed register $cmd_code on page $page"
				fi
			fi
		done
	done

	# Count fixes / value errors (pipe loop runs in a subshell).
	fix_count=$(wc -l < "$temp_file" 2>/dev/null || echo "0")
	local err_count
	err_count=$(wc -l < "$err_file" 2>/dev/null || echo "0")
	rm -f "$temp_file" "$err_file"

	if [[ "$err_count" -gt 0 ]]; then
		log_info "Device flashing incomplete: $err_count register I2C/value error(s); fixed $fix_count"
		return 1
	fi

	log_info "Device flashing completed. Fixed $fix_count registers"
	echo "$fix_count"
}

unsaved_marker()
{
	echo "$UNSAVED_DIR/${I2C_BUS}-${dev_addr,,}"
}

# Without the marker a failed STORE_USER cannot be recovered by a retry, so do not write.
mark_unsaved()
{
	{ mkdir -p "$UNSAVED_DIR" && date +%s > "$(unsaved_marker)"; } 2>/dev/null
}

clear_unsaved()
{
	rm -f "$(unsaved_marker)"
}

# Register writes fail while WRITE_PROTECT is set, so remove it before the first write.
# The previous value is put back on exit, after STORE_USER.
unlock_write_protect()
{
	i2c_cmd i2cset -y -f "$I2C_BUS" "$dev_addr" "$PAGE" "0x00" || return 1
	# Without the old value it cannot be restored, so do not unlock.
	WP_ORIG=$(i2cget -y -f "$I2C_BUS" "$dev_addr" "$WRITE_PROTECT" 2>/dev/null) || return 1
	cfg_to_int "$WP_ORIG" >/dev/null || return 1
	i2c_cmd i2cset -f -y "$I2C_BUS" "$dev_addr" "$WRITE_PROTECT" "$WP_VAL" bp
}

restore_write_protect()
{
	local rc=$? orig new
	[[ -n "$WP_ORIG" ]] || return 0
	orig=$(cfg_to_int "$WP_ORIG") && new=$(cfg_to_int "$WP_VAL") || return 0
	[[ "$orig" -eq "$new" ]] && return 0
	i2c_cmd i2cset -y -f "$I2C_BUS" "$dev_addr" "$PAGE" "0x00" &&
		i2c_cmd i2cset -f -y "$I2C_BUS" "$dev_addr" "$WRITE_PROTECT" "$WP_ORIG" bp &&
		return 0
	log_info "ERROR: failed to restore WRITE_PROTECT $WP_ORIG"
	# Runs from the EXIT trap: a controller left unlocked must not exit 0.
	[[ "$rc" -ne 0 ]] || exit 1
}

# Main execution.
main()
{
	log_info "Starting voltage regulator flash script for device: $DEVICE_NAME"

	# Validate inputs.
	validate_inputs "$@"

	# Load configuration.
	load_config "$CONFIG_FILE"

	# Get device address.
	dev_addr=$(get_device_address)
	log_info "Device address: $dev_addr"
	[[ -f "$(unsaved_marker)" ]] && had_unsaved=1

	# Validate revisions.
	validate_revisions
	if [[ $? -eq 0 ]]; then
		log_info "Revision validation passed - update allowed"
	else
		log_info "Revision validation failed - exiting"
		exit 1
	fi

	# The CRC check below stores to NVM, which already needs write protect removed.
	# Trap first: an interrupt during the unlock must still restore. WP_ORIG is empty until then.
	trap restore_write_protect EXIT
	unlock_write_protect || error_exit "Failed to remove write protect"

	# Validate CRC (skip if file is empty/not provided).
	if [[ -n "$CRC_FILE" ]]; then
		validate_crc
		if [[ $? -eq 0 ]]; then
			log_info "CRC validation passed - no update needed"
			exit 0
		else
			log_info "CRC validation failed - proceeding with update"
		fi
	else
		log_info "CRC file empty or not provided - skipping CRC validation, proceeding with update"
	fi

	mark_unsaved || error_exit "Cannot write the unsaved-update marker in $UNSAVED_DIR (set DPC_UNSAVED_DIR to a writable directory)"

	# Compare and flash device.
	fix_count=$(compare_and_flash_device) || error_exit "Device flashing failed (invalid CSV values or register write errors)"

	# Store to NVM if fixes were made, or if an earlier run wrote registers and did not store them.
	if [[ "$fix_count" -gt 0 || "$had_unsaved" -eq 1 ]]; then
		log_info "Storing changes to device..."
		store_user || error_exit "Failed to store changes"
		clear_unsaved
		log_info "Successfully updated $fix_count registers"

		# Update counter of flashed voltage regulators.
		if [ ! -f "$config_path/vr_updated_counter" ]; then
			echo 1 > "$config_path/vr_updated_counter"
		else
			vr_counter=$(< $config_path/vr_updated_counter)
			vr_counter=$((vr_counter+1))
			echo "$vr_counter" > "$config_path/vr_updated_counter"
		fi
	else
		clear_unsaved
		log_info "No changes needed"
	fi

	log_info "Script completed successfully"
}

# Execute main function with all arguments.
main "$@"
