PixelLab test rider (3 Dec 2026), made through the PixelLab API on the owner's account.
Character a46228a2-1c82-4429-ba03-8abcc3ff4b6a ("low top-down" view, 128 px, custom body).
back_00..07 = facing away (north), side_00..07 = facing right (east); 180 x 180, one pedal turn, frame 8 dropped (= frame 0).
Shown in the game by game_hd2d/scripts/sheet_rider.gd with --sheet-rider.
back_00..07 replaced the same day: PixelLab's north view had the bike turned towards the kerb (owner: "not facing the
right direction"). The north rotation was straightened with POST edit-image-pixen (back_straight_start.png, seed 11)
and re-animated from it (custom_start_frame; 128 x 176 frames padded to 180 x 180, tyres at y 152).
The first, angled loop is in old_angled_back/.
