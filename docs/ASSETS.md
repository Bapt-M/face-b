# Assets

Unless noted below, models and textures come from [Poly Haven](https://polyhaven.com) and are released under
[CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/). Credit is not required; authors are listed anyway.

Rebuild with `scripts/assets/build.sh` (needs Blender; `BLENDER` overrides its path). Downloads go to a temporary
directory outside the project. `catalog.json` is maintained by hand.

## Models

Each file is in `Sources/RoomKit/Resources`. Models were reduced to at most 40 000 triangles and re-exported as USDZ.

| File | Source | Author | Licence |
| --- | --- | --- | --- |
| `modern_wooden_cabinet.usdz` | https://polyhaven.com/a/modern_wooden_cabinet | Patrik Pangerl | CC0 1.0 |
| `mid_century_lounge_chair.usdz` | https://polyhaven.com/a/mid_century_lounge_chair | Kuutti Siitonen | CC0 1.0 |
| `side_table_01.usdz` | https://polyhaven.com/a/side_table_01 | James Ray Cock | CC0 1.0 |
| `hanging_picture_frame_01.usdz` | https://polyhaven.com/a/hanging_picture_frame_01 | James Ray Cock | CC0 1.0 |
| `hanging_picture_frame_02.usdz` | https://polyhaven.com/a/hanging_picture_frame_02 | James Ray Cock | CC0 1.0 |
| `hanging_picture_frame_03.usdz` | https://polyhaven.com/a/hanging_picture_frame_03 | James Ray Cock | CC0 1.0 |
| `fancy_picture_frame_01.usdz` | https://polyhaven.com/a/fancy_picture_frame_01 | Rob Tuytel, Rico Cilliers | CC0 1.0 |
| `desk_lamp_arm_01.usdz` | https://polyhaven.com/a/desk_lamp_arm_01 | Yann Kervran, Kuutti Siitonen | CC0 1.0 |
| `vintage_oil_lamp.usdz` | https://polyhaven.com/a/vintage_oil_lamp | Monsta3D | CC0 1.0 |
| `potted_plant_01.usdz` | https://polyhaven.com/a/potted_plant_01 | Rico Cilliers | CC0 1.0 |
| `potted_plant_02.usdz` | https://polyhaven.com/a/potted_plant_02 | Rico Cilliers | CC0 1.0 |
| `potted_plant_04.usdz` | https://polyhaven.com/a/potted_plant_04 | James Ray Cock | CC0 1.0 |
| `marble_bust_01.usdz` | https://polyhaven.com/a/marble_bust_01 | Rico Cilliers | CC0 1.0 |
| `horse_statue_01.usdz` | https://polyhaven.com/a/horse_statue_01 | Rico Cilliers | CC0 1.0 |
| `carved_wooden_elephant.usdz` | https://polyhaven.com/a/carved_wooden_elephant | Greg Zaal | CC0 1.0 |
| `ceramic_vase_01.usdz` | https://polyhaven.com/a/ceramic_vase_01 | James Ray Cock | CC0 1.0 |
| `brass_vase_01.usdz` | https://polyhaven.com/a/brass_vase_01 | Rico Cilliers | CC0 1.0 |
| `book_encyclopedia_set_01.usdz` | https://polyhaven.com/a/book_encyclopedia_set_01 | John Malcolm | CC0 1.0 |

`walnut_desk.usdz`, `glass_lamp.usdz` and `backlit_frame.usdz` were made for this project by `scripts/assets/desk.py`.
They are under the licence of the project; their wood is the CC0 texture `walnut_veneer` below.

## Textures

2K JPEG, unmodified, in `Resources/textures`. Normal maps use the OpenGL convention.

| Files | Source | Author | Licence |
| --- | --- | --- | --- |
| `textures/floor_diffuse.jpg` | https://polyhaven.com/a/wood_floor | Dimitrios Savva | CC0 1.0 |
| `textures/floor_normal.jpg` | https://polyhaven.com/a/wood_floor | Dimitrios Savva | CC0 1.0 |
| `textures/floor_roughness.jpg` | https://polyhaven.com/a/wood_floor | Dimitrios Savva | CC0 1.0 |
| `textures/wall_diffuse.jpg` | https://polyhaven.com/a/painted_plaster_wall | Amal Kumar | CC0 1.0 |
| `textures/wall_normal.jpg` | https://polyhaven.com/a/painted_plaster_wall | Amal Kumar | CC0 1.0 |
| `textures/wall_roughness.jpg` | https://polyhaven.com/a/painted_plaster_wall | Amal Kumar | CC0 1.0 |
| `textures/walnut_diffuse.jpg` | https://polyhaven.com/a/walnut_veneer | Jenelle van Heerden | CC0 1.0 |
| `textures/walnut_normal.jpg` | https://polyhaven.com/a/walnut_veneer | Jenelle van Heerden | CC0 1.0 |
| `textures/walnut_roughness.jpg` | https://polyhaven.com/a/walnut_veneer | Jenelle van Heerden | CC0 1.0 |

2K JPEG, recompressed, in `Resources/bake/textures`, for the realistic images only.

| Files | Source | Author | Licence |
| --- | --- | --- | --- |
| `oak_wood_planks_*.jpg` | https://polyhaven.com/a/oak_wood_planks | Dimitrios Savva | CC0 1.0 |
| `walnut_veneer_*.jpg` | https://polyhaven.com/a/walnut_veneer | Jenelle van Heerden | CC0 1.0 |

The images in `Resources/realistic` and `Resources/realistic-desk` are renders of the models and textures above, made with
`scripts/realistic/build.sh`.

## Conventions

- Units are metres, Y is up.
- Floor and furniture objects: origin at the centre of the base footprint, resting on y = 0.
- Wall objects: origin at the centre of the back face; the object spans z = 0 to its thickness.
- Every model faces +Z (towards the viewer when `rotationY` is 0).

## Named entities

The named entity is itself the one carrying the model component.

| Name | Files | Notes |
| --- | --- | --- |
| `photo` | the four frames | Flat picture surface facing +Z, UVs cover 0...1 upright. Replace its material to show a photo. |
| `bulb` | `desk_lamp_arm_01.usdz` (main table lamp) | Bulb mesh, centre near (0.19, 0.78, 0). The shade opens towards +X and down. |
| `bulb` | `vintage_oil_lamp.usdz` | Flame quad, centre near (0, 0.50, 0). |
| `modern_wooden_cabinet_body`, `_door_l`, `_door_r` | `modern_wooden_cabinet.usdz` | Sliding doors are separate. Top surface at y = 0.68. |
| `bulb`, `glass` | `glass_lamp.usdz` | Bulb and ribbed globe. The simple 3D makes the globe clear and lets it glow with the lamp. |
| `books` | `book_encyclopedia_set_01.usdz` | The twenty volumes merged. |

Other entities keep their source names.

## Changes to the sources

- Frame glazing and the oil lamp chimney are removed.
- Default pictures are cropped from the source artwork. `hanging_picture_frame_01` gets a plain cream card
  in place of its advertising placeholder.
- The oil lamp flame has its black background turned into transparency and is emissive.
- The desk lamp is turned so that its arm is seen from the side. Its base is the screw clamp: the clamp's
  grip sits about 0.09 m above the origin.
