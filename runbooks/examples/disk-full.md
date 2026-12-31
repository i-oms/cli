# A disk is full
Finds what uses the space. Nothing is deleted: every command here only reads.

1. `df -h`
2. Note the volume that is full, and how much is free now
3. `du -sk "$HOME"/* 2>/dev/null | sort -rn | head -n 15`
4. `du -sk "${TMPDIR:-/tmp}" 2>/dev/null`
5. Open the disk tool in the toolbox: caches, large files and duplicates each have a sheet
6. `df -h`
