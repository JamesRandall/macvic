; Ripples: waves of colour, worked out afresh for every picture.
;
; Written for MacVic, to be taken apart. This one starts where BASIC does with 8K or more plugged in, so MacVic
; plugs some in for it. (The screen's then at $1000, and the colours at $9400.)
;
; Four sine waves go by at their own speeds, two across and two down. Where they come to on each of the 506 places
; is a number, and that's looked up twice: once for a shade, and once for a colour.

        .include "lib/vic20.asm"

SCREEN  = $1000
INK     = $9400
SHAPES  = $1C00

TEMPO   = 8
STEPS   = 64

across  = $02                   ; how far on each wave is
along   = $03
down    = $04
below   = $05
row     = $06
sum     = $07
where   = $08                   ; (two bytes)
paint   = $0A                   ; (two)
sums    = $30                   ; the two that go across, added up: 22

        .org $1201
        .basic
        .run start

start:
        sei
        lda #$7F                ; no interrupts from the timers
        sta VIA2 + 14
        ldx #63
copy:   lda shades,x
        sta SHAPES,x
        dex
        bpl copy
        lda #0                  ; they all start from the same place
        sta across
        sta along
        sta down
        sta below
        lda #$CF                ; the screen at $1000, and the characters at $1C00
        sta VIC + 5
        lda #8
        sta COLOURS
        lda #12
        sta VOLUME
        jsr music_start

frame:
        lda RASTER
        cmp #125                ; below the picture, or in NTSC, nearly
        bcc frame
        jsr music
        inc across
        dec along
        dec along
        inc down
        dec below
        lda across
        and #1
        bne both
        inc below

both:   ldx #21
        ldy across
wide:   sty sum
        lda sine,y
        ldy along
        clc
        adc sine,y
        sta sums,x
        lda along
        clc
        adc #5
        sta along
        lda sum
        clc
        adc #9
        tay
        dex
        bpl wide
        lda along               ; back to where it was
        sec
        sbc #22 * 5
        sta along

        lda #0
        sta where
        sta paint
        lda #>SCREEN
        sta where+1
        lda #>INK
        sta paint+1
        lda #22
        sta row
high:   lda row                 ; what goes down, for this row
        asl
        asl
        asl
        adc down
        tax
        lda row
        asl
        asl
        adc below
        tay
        lda sine,x
        clc
        adc sine,y
        sta sum
        ldy #21
place:  lda sums,y
        clc
        adc sum
        tax
        lda shade,x
        sta (where),y
        lda colour,x
        sta (paint),y
        dey
        bpl place
        lda where
        clc
        adc #22
        sta where
        sta paint
        bcc same_page
        inc where+1
        inc paint+1
same_page:
        dec row
        bpl high
        jmp frame

        .include "lib/music.asm"

; Eight characters, from hardly anything to solid and back.
shades:
        .byte %10001000, %00000000, %00000000, %00000000, %10001000, %00000000, %00000000, %00000000
        .byte %10101010, %00000000, %10100010, %00000000, %10101010, %00000000, %00101010, %00000000
        .byte %10101010, %01010100, %10101010, %00010001, %10101010, %01000100, %10101010, %00010001
        .byte %11101110, %01010101, %10111010, %01010101, %11101110, %01010101, %10101010, %01010101
        .byte %11111111, %11010101, %11111111, %01010101, %11111111, %01010101, %11111111, %01010101
        .byte %11111111, %11111111, %11111111, %11111111, %11111111, %11111111, %11111111, %11111111
        .byte %11111111, %11010101, %11111111, %01010101, %11111111, %01010101, %11111111, %01010101
        .byte %11101110, %01010101, %10111010, %01010101, %11101110, %01010101, %10101010, %01010101

bassline:
        .byte 147, 0, 0, 0, 201, 0, 0, 0, 147, 0, 0, 0, 183, 0, 0, 0
        .byte 187, 0, 0, 0, 221, 0, 0, 0, 187, 0, 0, 0, 163, 0, 0, 0
        .byte 175, 0, 0, 0, 215, 0, 0, 0, 175, 0, 0, 0, 147, 0, 0, 0
        .byte 183, 0, 0, 0, 219, 0, 0, 0, 183, 0, 0, 0, 199, 0, 0, 0
melody:
        .byte 228, 0, 0, 0, 0, 0, 232, 0, 0, 0, 231, 0, 228, 0, 0, 0
        .byte 232, 0, 0, 0, 0, 0, 228, 0, 0, 0, 0, 0, 221, 0, 0, 0
        .byte 215, 0, 221, 0, 228, 0, 235, 0, 232, 0, 228, 0, 221, 0, 0, 0
        .byte 219, 0, 0, 0, 227, 0, 0, 0, 231, 0, 0, 0, 0, 0, 0, 0
drums:
        .byte 0, 0, 0, 0, 252, 0, 0, 0, 0, 0, 0, 0, 252, 0, 0, 0
        .byte 0, 0, 0, 0, 252, 0, 0, 0, 0, 0, 0, 0, 252, 0, 0, 0
        .byte 0, 0, 0, 0, 252, 0, 0, 0, 0, 0, 0, 0, 252, 0, 0, 0
        .byte 0, 0, 0, 0, 252, 0, 0, 0, 0, 0, 0, 0, 252, 0, 0, 0
chords:
        .byte 201, 209, 219
        .byte 201, 209, 221
        .byte 201, 215, 221
        .byte 199, 207, 219

; For each sum, a shade,
shade:
        .byte 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7
        .byte 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7
        .byte 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7
        .byte 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7
        .byte 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7
        .byte 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7
        .byte 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7
        .byte 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7
        .byte 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7
        .byte 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7
        .byte 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7
        .byte 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7
        .byte 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7
        .byte 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7
        .byte 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7
        .byte 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7
; and a colour: blue, purple, red, yellow, white, yellow, green and cyan.
colour:
        .byte 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6
        .byte 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4
        .byte 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2
        .byte 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7
        .byte 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1
        .byte 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7
        .byte 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5
        .byte 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3
        .byte 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6
        .byte 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4
        .byte 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2
        .byte 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7
        .byte 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1
        .byte 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7
        .byte 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5
        .byte 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3

; Once up and down in 256 steps, from 0 to 63.
sine:
        .byte 32, 32, 33, 34, 35, 35, 36, 37, 38, 38, 39, 40, 41, 41, 42, 43
        .byte 44, 44, 45, 46, 46, 47, 48, 48, 49, 50, 50, 51, 51, 52, 53, 53
        .byte 54, 54, 55, 55, 56, 56, 57, 57, 58, 58, 59, 59, 59, 60, 60, 60
        .byte 61, 61, 61, 61, 62, 62, 62, 62, 62, 63, 63, 63, 63, 63, 63, 63
        .byte 63, 63, 63, 63, 63, 63, 63, 63, 62, 62, 62, 62, 62, 61, 61, 61
        .byte 61, 60, 60, 60, 59, 59, 59, 58, 58, 57, 57, 56, 56, 55, 55, 54
        .byte 54, 53, 53, 52, 51, 51, 50, 50, 49, 48, 48, 47, 46, 46, 45, 44
        .byte 44, 43, 42, 41, 41, 40, 39, 38, 38, 37, 36, 35, 35, 34, 33, 32
        .byte 32, 31, 30, 29, 28, 28, 27, 26, 25, 25, 24, 23, 22, 22, 21, 20
        .byte 19, 19, 18, 17, 17, 16, 15, 15, 14, 13, 13, 12, 12, 11, 10, 10
        .byte 9, 9, 8, 8, 7, 7, 6, 6, 5, 5, 4, 4, 4, 3, 3, 3
        .byte 2, 2, 2, 2, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0
        .byte 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 2, 2, 2
        .byte 2, 3, 3, 3, 4, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9
        .byte 9, 10, 10, 11, 12, 12, 13, 13, 14, 15, 15, 16, 17, 17, 18, 19
        .byte 19, 20, 21, 22, 22, 23, 24, 25, 25, 26, 27, 28, 28, 29, 30, 31
