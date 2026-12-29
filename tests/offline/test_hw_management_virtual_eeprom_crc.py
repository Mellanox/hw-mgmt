#!/usr/bin/env python3
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause
#
# Unit tests for the mock system EEPROM in the virtual platform archives.
#
# vpd_info is in the ONIE TlvInfo format, and its last TLV holds the CRC-32 of
# everything before the CRC value. Verifies: the stored CRC-32 of every archive
# matches the computed one (Bug 5517197).

import tarfile
import zlib

import pytest

pytestmark = pytest.mark.offline

VPD_INFO = "hw-management/eeprom/vpd_info"


def test_vpd_info_crc32(project_root):
    archives = sorted((project_root / "usr" / "etc" / "hw-management-virtual").glob("hwmgmt_*.tgz"))
    assert archives, "no virtual platform archives found"

    for archive in archives:
        with tarfile.open(archive) as tar:
            data = tar.extractfile(VPD_INFO).read()

        # Header: "TlvInfo\0", version, 2-byte length of the TLVs that follow
        assert data[:9] == b"TlvInfo\x00\x01", archive.name
        end = 11 + int.from_bytes(data[9:11], "big")
        # CRC-32 TLV: type 0xfe, length 4
        assert data[end - 6:end - 4] == b"\xfe\x04", archive.name

        stored = int.from_bytes(data[end - 4:end], "big")
        computed = zlib.crc32(data[:end - 4])
        assert stored == computed, f"{archive.name}: stored 0x{stored:08x}, computed 0x{computed:08x}"
