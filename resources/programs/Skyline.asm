; Skyline: colour bars behind a city, letters cut out of the dark, a scroller and a tune.
;
; Written for MacVic, to be taken apart, and for a VIC-20 with nothing plugged into it: all of this, with its picture
; and its characters, is in the 3½K that's there. Open it in the debugger and step through a frame.
;
; The VIC-I has one register for the background and the border. Writing it once a line, while the beam's off the
; edge of the picture, is all the bars are; and characters that are solid but for their holes make the letters.

        .include "lib/vic20.asm"

SCREEN  = $1E00                 ; 28 across and 18 down, to fill the picture from side to side
INK     = $9600                 ; the colours
SHAPES  = $1C00                 ; the characters
LINES    = $1B00                 ; a colour for each line
SKY     = $1A00                 ; and what it is without any bars
SCROLL  = SHAPES + 8 * 8        ; the characters that the scroller moves through
ROW     = SCREEN + 16 * 28

TITLE   = 40                    ; where the letters are among the lines, and the scroller
SIGN    = 160
NUMBER  = 5                     ; how many bars

TEMPO   = 7
STEPS   = 64

phase   = $02
count   = $03
fine    = $04
next    = $05                   ; (two bytes)
glyph   = $07                   ; the letter that's coming in: eight bytes
from    = $0F                   ; (two)
place   = $11                   ; where each bar was drawn
slide   = $17

        .org $1001
        .basic                  ; a line of BASIC that starts it
        .run start

start:
        sei
        lda #$7F                ; no interrupts from the timers
        sta VIA2 + 14
        jsr standard
        jsr build
        jsr picture
        jsr music_start
        lda #15
        sta VOLUME
        lda #0
        sta phase
        sta fine
        sta slide
        lda #<message
        sta next
        lda #>message
        sta next+1

frame:
first = * + 1
        lda #33                 ; half the line that the bars start on
wait:   cmp RASTER
        bne wait
early = * + 1
        ldx #12                 ; to the end of it, where nobody will see
edge:   dex
        bne edge
        ldy #0
; Once round here is just a line: 71 cycles, or 65 in NTSC, where three numbers in it are changed.
line:   lda LINES,y
        sta COLOURS
pause = * + 1
        ldx #10
spin:   dex
        bne spin
odd:    bit $24
        nop
        iny
last = * + 1
        cpy #208
        bne line
        lda #8
        sta COLOURS

        jsr rub
        jsr draw
        jsr rainbow
        jsr along
        jsr music
        inc phase
        inc phase
        inc slide
        jmp frame

; Is it a PAL machine, whose picture has more lines? If not, everything's further up and to the left.
standard:
        ldx #0
        ldy #30
look:   lda RASTER
        cmp #$88
        bcs pal
        dex
        bne look
        dey
        bne look
        lda #20
        sta first
        lda #9
        sta pause
        lda #17
        sta early
        lda #174                ; and there's less time between pictures, so there's no reflection
        sta last
        lda #$AD                ; LDA, that takes 4 cycles, for a BIT and a NOP that take 5
        sta odd
        lda #0
        sta VIC
        sta odd + 1
        lda #36
        bne both
pal:    lda #6
        sta VIC
        lda #49
both:   sta VIC + 1
        lda #28 | $80
        sta VIC + 2
        lda #18 << 1
        sta VIC + 3
        lda #$FF
        sta VIC + 5
        rts

build:  ldx #8 * 8 - 1
sh1:    lda drawn,x
        sta SHAPES,x
        dex
        bpl sh1
        lda #0
        ldx #28 * 8
sh2:    sta SCROLL-1,x
        dex
        bne sh2
        rts

; What's where: the picture's in letters, whose low bits are the characters.
picture:
        ldx #0
pc1:    lda letters,x
        and #7
        sta SCREEN + 28,x
        lda city,x
        and #7
        sta SCREEN + 13 * 28,x
        lda #0
        sta INK,x
        sta INK + $100,x
        inx
        cpx #7 * 28
        bne pc1
pc2:    sta INK,x
        sta INK + $100,x
        inx
        bne pc2
        ldx #27
pc3:    lda #0
        sta SCREEN,x
        sta SCREEN + 8 * 28,x
        sta SCREEN + 9 * 28,x
        sta SCREEN + 10 * 28,x
        sta SCREEN + 11 * 28,x
        sta SCREEN + 12 * 28,x
        lda #1
        sta SCREEN + 15 * 28,x
        sta SCREEN + 17 * 28,x
        sta INK + 16 * 28,x
        txa
        clc
        adc #8
        sta ROW,x
        dex
        bpl pc3
        ldy #0                  ; the sky, from how many lines there are of each colour
        ldx #0
pc4:    lda dusk,x
        sta count
        inx
pc4a:   lda dusk,x
        sta SKY,y
        sta LINES,y
        iny
        dec count
        bne pc4a
        inx
        cpy #208
        bcc pc4
        ldx #NUMBER - 1
        lda #0
pc5:    sta place,x
        dex
        bpl pc5
        rts

; Takes the bars off where they were,
rub:    lda #NUMBER - 1
        sta count
rb1:    ldx count
        ldy place,x
        ldx #9
rb2:    lda SKY,y
        sta LINES,y
        iny
        dex
        bne rb2
        dec count
        bpl rb1
        rts
; and puts them where they are, each a bit behind the last.
draw:   lda #NUMBER - 1
        sta count
dr1:    lda count
        asl
        asl
        asl
        asl
        adc phase
        tax
        lda sine,x
        ldx count
        sta place,x
        tay
        lda starts,x
        tax
dr2:    lda rainbows,x
        beq dr3
        sta LINES,y
        iny
        inx
        bne dr2
dr3:    dec count
        bpl dr1
        rts

; The colours that show through the letters go by, and the scroller has its own.
rainbow:
        lda slide
        lsr
        and #31
        tax
        ldy #55
rn1:    lda spectrum,x
        sta LINES + TITLE,y
        inx
        txa
        and #31
        tax
        dey
        bpl rn1
        lda #$6E
        ldy #7
rn2:    sta LINES + SIGN,y
        dey
        bpl rn2
        rts

; Everything in the scroller a place to the left. A new letter's fetched when there's none left of the last.
along:  dec fine
        bpl sc3
        lda #7
        sta fine
        ldy #0
sc0:    lda (next),y
        bpl sc1
        lda #<message
        sta next
        lda #>message
        sta next+1
        bne sc0
sc1:    inc next
        bne sc1a
        inc next+1
sc1a:   sty from+1              ; the ROM has its shape
        asl
        rol from+1
        asl
        rol from+1
        asl
        rol from+1
        sta from
        lda from+1
        ora #$80
        sta from+1
        ldy #7
sc2:    lda (from),y
        sta glyph,y
        dey
        bpl sc2
sc3:    ldx #7
sc4:    asl glyph,x
        rol SCROLL + 27 * 8,x
        rol SCROLL + 26 * 8,x
        rol SCROLL + 25 * 8,x
        rol SCROLL + 24 * 8,x
        rol SCROLL + 23 * 8,x
        rol SCROLL + 22 * 8,x
        rol SCROLL + 21 * 8,x
        rol SCROLL + 20 * 8,x
        rol SCROLL + 19 * 8,x
        rol SCROLL + 18 * 8,x
        rol SCROLL + 17 * 8,x
        rol SCROLL + 16 * 8,x
        rol SCROLL + 15 * 8,x
        rol SCROLL + 14 * 8,x
        rol SCROLL + 13 * 8,x
        rol SCROLL + 12 * 8,x
        rol SCROLL + 11 * 8,x
        rol SCROLL + 10 * 8,x
        rol SCROLL + 9 * 8,x
        rol SCROLL + 8 * 8,x
        rol SCROLL + 7 * 8,x
        rol SCROLL + 6 * 8,x
        rol SCROLL + 5 * 8,x
        rol SCROLL + 4 * 8,x
        rol SCROLL + 3 * 8,x
        rol SCROLL + 2 * 8,x
        rol SCROLL + 1 * 8,x
        rol SCROLL + 0 * 8,x
        dex
        bmi sc5
        jmp sc4
sc5:    rts

        .include "lib/music.asm"

letters:
        .raw "@CAB@AB@@CAB@@CA@AA@A@AB@@CA"
        .raw "@@@@@A@@@@A@@@@A@AA@A@A@@@@A"
        .raw "@D@E@A@AA@A@AAAA@AA@A@A@AAAA"
        .raw "@A@A@A@@@@A@AAAA@AA@A@A@AAAA"
        .raw "@A@A@A@@@@A@AAAA@AA@A@A@AAAA"
        .raw "@A@A@A@AA@A@@@@AD@@EA@A@@@@A"
        .raw "@A@A@A@AA@AD@@EAADEAA@AD@@EA"
city:   .raw "G@FF@@F@@@FFF@@@@FF@@FF@GF@G"
        .raw "FFFFGFFFFGFFFFFGFFFFGFFFFFGF"

; Eight characters: a hole, a solid one, holes with a corner off, and two sorts of roof.
drawn:  .byte 0, 0, 0, 0, 0, 0, 0, 0
        .byte 255, 255, 255, 255, 255, 255, 255, 255
        .byte %11111000, %11100000, %11000000, %10000000, %10000000, 0, 0, 0
        .byte %00011111, %00000111, %00000011, %00000001, %00000001, 0, 0, 0
        .byte 0, 0, 0, %10000000, %10000000, %11000000, %11100000, %11111000
        .byte 0, 0, 0, %00000001, %00000001, %00000011, %00000111, %00011111
        .byte 255, %10011001, %10011001, 255, 255, %10011001, %10011001, 255
        .byte %00010000, %00010000, %00111000, %01111100, 255, %11011011, 255, 255

; The bars, from top to bottom: a background, and the border that's nearest to it.
rainbows: .byte $2A, $2A, $AA, $AF, $1F, $AF, $AA, $2A, $2A, 0
        .byte $5D, $5D, $DD, $DF, $1F, $DF, $DD, $5D, $5D, 0
        .byte $6E, $6E, $EE, $EB, $1B, $EB, $EE, $6E, $6E, 0
        .byte $4C, $4C, $CC, $CF, $1F, $CF, $CC, $4C, $4C, 0
        .byte $8A, $8A, $9F, $7F, $1F, $7F, $9F, $8A, $8A, 0
starts: .byte 0, 10, 20, 30, 40
dusk:   .byte 10, $08, 1, $6E, 5, $08, 1, $6E, 3, $08, 1, $6E, 2, $08, 1, $6E, 1, $08, 1, $6E, 1, $08, 5, $6E
        .byte 64, $6E
        .byte 6, $6E, 1, $4C, 3, $6E, 1, $4C, 2, $6E, 1, $4C, 1, $6E, 7, $4C, 1, $2A, 2, $4C, 1, $2A, 1, $4C, 6, $2A
        .byte 1, $8A, 1, $2A, 5, $8A, 1, $9F, 1, $8A, 4, $9F, 2, $7F, 8, $1F
        .byte 24, $08
        .byte 2, $1F, 1, $08, 2, $7F, 2, $08, 2, $8A, 2, $08, 1, $2A, 3, $08, 1, $2A, 3, $08, 1, $4C, 4, $08, 1, $6E, 7, $08
spectrum:
        .byte $28, $28, $A8, $88, $88, $98, $98, $78, $78, $F8, $F8, $D8, $D8, $58, $58, $B8
        .byte $B8, $38, $38, $E8, $E8, $68, $68, $C8, $C8, $48, $48, $C8, $A8, $A8, $28, $28

message:
        .screen "hello from a vic-20 with nothing plugged into it.   3583 bytes, four voices, sixteen colours and one register for all of these lines ...   made for macvic.   "
        .byte 255

bassline:
        .byte 183, 0, 183, 0, 0, 0, 219, 0, 183, 0, 183, 0, 175, 0, 159, 0
        .byte 163, 0, 163, 0, 0, 0, 209, 0, 163, 0, 163, 0, 175, 0, 183, 0
        .byte 135, 0, 135, 0, 0, 0, 195, 0, 135, 0, 135, 0, 147, 0, 159, 0
        .byte 175, 0, 175, 0, 0, 0, 215, 0, 175, 0, 175, 0, 163, 0, 159, 0
melody:
        .byte 207, 0, 219, 0, 223, 0, 225, 0, 0, 0, 223, 0, 219, 0, 207, 0
        .byte 209, 0, 219, 0, 225, 0, 228, 0, 0, 0, 225, 0, 219, 0, 209, 0
        .byte 215, 0, 225, 0, 231, 0, 228, 0, 0, 0, 225, 0, 215, 0, 207, 0
        .byte 201, 0, 215, 0, 223, 0, 228, 0, 231, 0, 228, 0, 223, 0, 215, 0
drums:
        .byte 200, 0, 253, 0, 250, 0, 253, 0, 200, 0, 253, 0, 250, 0, 253, 0
        .byte 200, 0, 253, 0, 250, 0, 253, 0, 200, 0, 253, 0, 250, 0, 253, 0
        .byte 200, 0, 253, 0, 250, 0, 253, 0, 200, 0, 253, 0, 250, 0, 253, 0
        .byte 200, 0, 253, 0, 250, 0, 253, 0, 200, 0, 253, 0, 250, 0, 253, 0
chords:
        .byte 219, 225, 231
        .byte 209, 219, 225
        .byte 215, 225, 231
        .byte 215, 223, 228

; Once up and down in 256 steps, from 0 to 199.
sine:
        .byte 0, 0, 0, 0, 0, 1, 1, 1, 2, 2, 3, 4, 4, 5, 6, 7
        .byte 8, 9, 10, 11, 12, 13, 14, 15, 17, 18, 20, 21, 23, 24, 26, 27
        .byte 29, 31, 33, 35, 36, 38, 40, 42, 44, 46, 48, 50, 53, 55, 57, 59
        .byte 61, 64, 66, 68, 71, 73, 75, 78, 80, 82, 85, 87, 90, 92, 95, 97
        .byte 100, 102, 104, 107, 109, 112, 114, 117, 119, 121, 124, 126, 128, 131, 133, 135
        .byte 138, 140, 142, 144, 146, 149, 151, 153, 155, 157, 159, 161, 163, 164, 166, 168
        .byte 170, 172, 173, 175, 176, 178, 179, 181, 182, 184, 185, 186, 187, 188, 189, 190
        .byte 191, 192, 193, 194, 195, 195, 196, 197, 197, 198, 198, 198, 199, 199, 199, 199
        .byte 199, 199, 199, 199, 199, 198, 198, 198, 197, 197, 196, 195, 195, 194, 193, 192
        .byte 191, 190, 189, 188, 187, 186, 185, 184, 182, 181, 179, 178, 176, 175, 173, 172
        .byte 170, 168, 166, 164, 163, 161, 159, 157, 155, 153, 151, 149, 146, 144, 142, 140
        .byte 138, 135, 133, 131, 128, 126, 124, 121, 119, 117, 114, 112, 109, 107, 104, 102
        .byte 100, 97, 95, 92, 90, 87, 85, 82, 80, 78, 75, 73, 71, 68, 66, 64
        .byte 61, 59, 57, 55, 53, 50, 48, 46, 44, 42, 40, 38, 36, 35, 33, 31
        .byte 29, 27, 26, 24, 23, 21, 20, 18, 17, 15, 14, 13, 12, 11, 10, 9
        .byte 8, 7, 6, 5, 4, 4, 3, 2, 2, 1, 1, 1, 0, 0, 0, 0
