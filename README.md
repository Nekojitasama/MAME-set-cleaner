# MAME-set-cleaner
Get rid off "games" like casino machines and reduce the size of your ROMs folder.

## Python CLI

Use the new Python cleaner for a cleaner codebase and easier GUI packaging later:

```bash
python3 clean_my_set.py --rom-path /chemin/vers/roms/mame
```

Or launch the UI directly:

```bash
python3 clean_my_set.py --gui
```

Or use the helper launcher:

```bash
./launch_gui.sh
```

If the environment has no graphical display, `launch_gui.sh` will try to use `xvfb-run` automatically.

Options:

- `--yes` : delete without interactive confirmation
- `--dry-run` : show matching ROM files without deleting them

## Future GUI

The script is structured with a `MAMESetCleaner` class so it can be imported into a GUI frontend later.
