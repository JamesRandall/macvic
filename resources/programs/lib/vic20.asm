; The VIC-20's chips and the KERNAL's calls, by name.

VIC     = $9000                 ; left edge, top edge, columns, rows, raster, where from, pen, paddles
RASTER  = $9004                 ; half the line it's drawing
BASS    = $900A                 ; the voices: 128 and up is on, and higher's higher
ALTO    = $900B
SOPRANO = $900C
NOISE   = $900D
VOLUME  = $900E                 ; and the auxiliary colour, in the high half
COLOURS = $900F                 ; background in the high half, 8 for not reversed, and the border
VIA1    = $9110
VIA2    = $9120

CHROUT  = $FFD2
GETIN   = $FFE4
