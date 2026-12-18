# Veloscape development

Open game_hd2d/project.godot with Godot 4.7.2. Keep the project inside this checkout. It reads assets and worlds from the parent directory. The Windows launcher is Veloscape.bat. Run setup.bat on a fresh Windows machine to install local dependencies.

The game uses the Heatherwick street assets and the Garage v14 models. Keep all ten files in assets/models/garage_v14. Each is a complete animated rider and bike. The Garage and the road share scripts/garage_pair.gd under game_hd2d. The Classic Road option uses the older rider code.

## Backlog

Work is listed in BACKLOG.md. Read it before starting. Take the top unowned item under Now unless told otherwise and put your name on it. Keep to one item per commit, with the item's ID in the commit message. If you find another problem on the way, add it to the Inbox there and leave it for its own commit. Move finished items to Done with the date and commit.

## Smoke test

With Godot 4.7.2 on PATH, from the repository root run

    godot --headless --path game_hd2d --import
    godot --path game_hd2d -- --world=sogocycle-route --start-km=4.017 --autostart --no-tour --camera=chase --weather=clear --season=spring --power=165 --time=12

The second command needs a graphical environment. For Garage testing add --menu-page=garage in place of --autostart. To select a pairing for a single run use --kit=rider_model:pixel_f,bike_model:wilier.

Keep the repository private. Route files include geographic data. Keep ride history, local credentials, generated caches, tool installations and exported builds outside source control.
