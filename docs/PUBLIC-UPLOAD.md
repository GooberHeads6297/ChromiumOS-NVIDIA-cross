# Public upload

Publish this repository with git. Do not zip or copy the working folder.

## Keep these files local

| Path | Why it stays local |
| --- | --- |
| `vendor/` | NVIDIA driver bundle and extracted userspace |
| `safety/machine.local.conf` | This machine's disk serials |
| `overlay/.../amdgpu-raphael-firmware/files/*.bin` | Staged AMDGPU firmware |
| `*.rom` | VBIOS dumps |

Copy `safety/machine.local.conf.example` to `safety/machine.local.conf` on each
machine. Fetch NVIDIA and AMDGPU files with the scripts in `tools/`.

## Check before publishing

```bash
./tools/check-public-upload.sh
```

The check fails if a local-only file is tracked, if the license or trademark
notice is missing, or if a local disk identifier appears in a publishable file.

## License and trademarks

Source in this repository is under the BSD 3-Clause license in `LICENSE`.
Third-party names and fetched vendor files keep their own licenses. See
`TRADEMARKS.md`.
