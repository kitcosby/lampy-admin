# supervisor/ — intentionally empty

The live supervisor config (`/etc/supervisor/conf.d/lampy.conf`) is
**not captured** in this repo: its `[program:forum]` `environment=`
line carries literal credential values, and this repo is public.
Excluded whole per the secrets rule — see the Exclusions section of
[../MANIFEST.md](../MANIFEST.md), which records the live file's
sha256 so drift remains detectable.

The supervisor target of `config_gate.py` still operates on the live
file on the distro; only the repo snapshot is withheld. If the forum
credentials ever move out of the config into a referenced secrets
file, this directory is where the config lands.
