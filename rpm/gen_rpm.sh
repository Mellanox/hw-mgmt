#!/bin/bash
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2022-2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause



# Find the list of files

# Find version
RPM_VERSION=`grep "hw-management" ../debian/changelog | head -n1 | cut -d "(" -f2 | cut -d ")" -f1`

# Build RPM
rpmbuild -ba --define="version ${RPM_VERSION}" hw-management.spec
