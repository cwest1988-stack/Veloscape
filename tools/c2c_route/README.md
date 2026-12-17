# The Coast to Coast route (journeys/c2c.gpx)

Made 9 Dec 2026 for the Coast to Coast journey (owner: "Coast 2 Coast UK Route. whitehaven to sunderland").
The route is National Cycle Route 7 as mapped in OpenStreetMap, from Whitehaven harbour to Roker, Sunderland:
220.8 km, 5,975 points, no heights (the builder takes them from the elevation map).

1. `extract.py` pulls the ways of the cycle-route relations (NCN 7 / 71, the C2C relations) out of the builder's
   own county map files (no download):

       .venv\Scripts\python.exe -I tools\c2c_route\extract.py <work>\c2c_ways.pkl ^
           %USERPROFILE%\.veloscape\cache\regions\cumbria\cumbria.osm.pbf ^
           %USERPROFILE%\.veloscape\cache\regions\northumberland\northumberland.osm.pbf ^
           %USERPROFILE%\.veloscape\cache\regions\durham\durham.osm.pbf ^
           %USERPROFILE%\.veloscape\cache\regions\tyne-and-wear\tyne-and-wear.osm.pbf

2. `route.py` finds the shortest way along them from the harbour (NCN 7 preferred, the others x2.5 only to bridge
   its gaps, "alternative" members x4), prints what it is made of, and writes the GPX:

       .venv\Scripts\python.exe -I tools\c2c_route\route.py <work>\c2c_ways.pkl 54.9181 -1.3623 --gpx journeys\c2c.gpx

Then build the journey (builder/build_journey.py; see CLAUDE.md, "Journeys").
