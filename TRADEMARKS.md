# Trademarks and third-party owners

This repository is an independent ChromiumOS board project. It is not
affiliated with, endorsed by, or sponsored by the owners named below.

The names, logos, screenshots, and game imagery in this repository are used
only to identify the hardware, software, and titles that the board was tested
with. All trademarks remain the property of their respective owners.

## Project

The board overlay, helper scripts, and documentation in this repository are
the work of the ChromiumOS-NVIDIA-cross authors, except where a file says
otherwise.

## Platform and graphics

| Name | Owner |
| --- | --- |
| Chromium, ChromiumOS, Chrome, ChromeOS | Google LLC |
| NVIDIA, GeForce, RTX, CUDA, G-SYNC | NVIDIA Corporation |
| AMD, Ryzen, Radeon | Advanced Micro Devices, Inc. |
| Debian | Software in the Public Interest, Inc. and the Debian project |
| Linux | Linus Torvalds |

NVIDIA userspace, GSP firmware, and the NVIDIA Linux driver bundle are
NVIDIA proprietary software. They are fetched by `tools/fetch-nvidia.sh` and
are not redistributed from this repository.

## Desktop apps and games shown

| Name | Owner |
| --- | --- |
| Steam, Steam client artwork, Proton | Valve Corporation |
| Minecraft, Minecraft Java Edition, Minecraft launcher | Mojang Studios / Microsoft Corporation |
| Gray Zone Warfare | MADFINGER Games, a.s. |
| Unreal Engine | Epic Games, Inc. |
| Wine | Wine authors / Wine project |
| GE-Proton | GloriousEggroll and contributors |

Game screenshots show those titles running on this board. They do not grant
any right to redistribute the games, launchers, or store assets.

## Firmware and drivers fetched at build time

| Component | Owner |
| --- | --- |
| NVIDIA open GPU kernel modules | NVIDIA Corporation, dual MIT/GPL as published upstream |
| NVIDIA proprietary userspace and firmware | NVIDIA Corporation |
| AMDGPU firmware for Raphael | Advanced Micro Devices, Inc. |

Fetch those files locally. Do not commit `vendor/` or the staged firmware
binaries.
