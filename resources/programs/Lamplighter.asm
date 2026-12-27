; Lamplighter: a game. Light every lamp in the street, and don't let the wind catch you.
;
; Written for MacVic, to be taken apart, and for a VIC-20 with nothing plugged into it. The joystick walks and
; climbs. Fire burns a flare, that stops the wind for a while, and there are three of those to a street.
;
; The characters are twice as high as usual here (that's a bit in the VIC-I), so the whole screen's only 22 by 11,
; and one byte says where anything is on it. The ROMs aren't used once it's started, so their memory's free too.

        .include "lib/vic20.asm"

SCREEN  = $1E00
INK     = $9600
SHAPES  = $1800                 ; sixteen bytes each
MAP     = $0200                 ; what's behind the people

SPACE   = 32                    ; in the letters, and from 64 the ones made here
HOUSE   = 64
WINDOW  = 65
LADDER  = 66
DARK   = 67
BRIGHT     = 68
HEART   = 69
FLARE   = 70
GROUND  = 71
MAN     = 72                    ; standing, half a place along (two), and half a place down (two)
WIND    = 77
STRIDE  = 82
DRAWN   = 9                     ; how many come from the table

LAMPS   = 10
NIGHT   = $6E

seed    = $02                   ; (two bytes)
level   = $04
lives   = $05
flares  = $06
lit     = $07
calm    = $08                   ; how long the wind's stopped for
playing = $09
stick   = $0A                   ; 1 up, 2 down, 4 left, 8 right, 16 fire: a bit set is pushed
winds   = $0B                   ; how many there are
pace    = $0C                   ; frames until the lamplighter moves, and the wind
gust    = $0D
who     = $0E
row     = $0F
col     = $10
work    = $11
from    = $12                   ; (two)
to      = $14                   ; (two)
effect  = $16                   ; a sound's pitch, how that changes, and how long's left
bend    = $17
left    = $18
held    = $19
ticks   = $1A
xs      = $20                   ; where they are in halves of a place: the lamplighter, then the wind
ys      = $26
ways    = $2C                   ; and where the wind's going: 1 up, 2 down, 4 left, 8 right

        .org $1001
        .basic
        .run start

start:
        sei
        cld
        lda #$7F                ; no interrupts from the timers
        sta VIA2 + 14
        sta VIA1 + 14
        lda #0
        sta VIA1 + 3            ; the joystick's an input, on two chips
        jsr make
        lda #$FE                ; the screen at $1E00, and the characters at $1800
        sta VIC + 5
        lda #11 << 1 | 1        ; eleven rows of the tall ones
        sta VIC + 3
        lda #10
        sta VOLUME
        lda #NIGHT
        sta COLOURS
        ldx #21
top:    lda status,x
        sta SCREEN,x
        lda paint,x
        sta INK,x
        dex
        bpl top

title:
        lda #0
        sta playing
        lda #5
        sta level
        jsr street
        ldx #21
words:  lda name,x
        sta MAP + 4 * 22,x
        sta SCREEN + 4 * 22,x
        lda press,x
        sta MAP + 10 * 22,x
        sta SCREEN + 10 * 22,x
        lda #1
        sta INK + 4 * 22,x
        sta INK + 10 * 22,x
        dex
        bpl words
idle:   jsr frame
        lda stick
        and #16
        beq idle

        ldx #5                  ; a new game
        lda #"0"
zero:   sta SCREEN,x
        dex
        bpl zero
        sta playing
        lda #0
        sta level
        lda #3
        sta lives
        lda #16                 ; (fire's still down)
        sta held

next:   inc level
again:  jsr street
        lda #3
        sta flares
        jsr count
play:   jsr frame
        lda lit
        cmp #LAMPS
        beq won
        jsr caught
        bcc play

        ldy #fall - sounds              ; the wind had them
        jsr sound
        lda #$2A
        jsr wait
        dec lives
        bne again
        jsr count
        jsr best
        jmp title

won:    ldy #rise - sounds
        jsr sound
        lda #$8F                ; it's as bright as day
        jsr wait
        ldy level               ; a hundred for each street so far
bonus:  ldx #3
        jsr add
        dey
        bne bonus
        jmp next

; A second of nothing but sound, with the sky a colour.
wait:   sta COLOURS
        lda #50
        sta work
wt1:    jsr blank
        dec work
        bne wt1
        lda #NIGHT
        sta COLOURS
        rts

; One picture's worth of everything.
frame:
        jsr blank
        ldx #4                  ; take them all off,
        stx who
fr1:    jsr where
        jsr behind
        inx
        jsr behind
        txa
        clc
        adc #21
        tax
        jsr behind
        dec who
        bpl fr1
        jsr people              ; move them,
        ldx #4                  ; and put them back
        stx who
fr2:    ldx who
        beq fr3
        cpx winds
        beq fr4
        bcs fr6
        bcc fr4
fr3:    lda playing
        beq fr6
fr4:    jsr where
        lda who
        beq fr5
        ldy #WIND
        lda calm
        cmp #1                  ; white when it's stopped, and cyan if not
        lda #3
        bcc fr5a
        lda #1
        bcs fr5a
fr5:    ldy #MAN
        lda #1
fr5a:   sta work
        jsr place
fr6:    dec who
        bpl fr2
        rts

; Waits for the top of the picture, reads the joystick and sees to the sound.
blank:  lda RASTER
        beq blank
bl1:    lda RASTER
        bne bl1
        lda #0
        sta VIA2 + 2            ; the joystick's right is a line of the keyboard's
        lda VIA2
        and #$80
        eor #$80
        lsr
        lsr
        lsr
        lsr
        sta stick
        lda #$FF
        sta VIA2 + 2
        lda VIA1 + 1
        eor #$FF
        lsr
        lsr
        and #15                 ; up, down, left and fire
        cmp #8
        and #7
        bcc bl2
        ora #16
bl2:    ora stick
        sta stick

        lda left
        beq bl3
        dec left
        bne bl4
        lda #0
        sta SOPRANO
        sta NOISE
bl3:    rts
bl4:    lda effect
        clc
        adc bend
        ora #$80
        sta effect
        sta SOPRANO
        rts

; Starts a sound: Y's where its three numbers are among them.
sound:  ldx #0
no1:    lda sounds,y
        sta effect,x
        iny
        inx
        cpx #3
        bne no1
        rts

; Everyone's move, if it's time for it.
people:
        inc ticks
        dec gust
        bne pe2
        lda #12                 ; faster every street, up to a point
        sec
        sbc level
        cmp #5
        bcs pe1
        lda #5
pe1:    sta gust
        lda calm
        bne pe2
        ldx winds
blow:   jsr breeze
        dex
        bne blow
pe2:    lda playing
        beq pe9
        lda calm
        beq pe3
        dec calm
pe3:    lda stick               ; a flare, when fire's first pushed
        and #16
        cmp held
        sta held
        beq pe4
        lda held
        beq pe4
        lda flares
        beq pe4
        dec flares
        jsr count
        lda #120
        sta calm
        ldy #burn - sounds
        jsr sound
pe4:    dec pace
        bne pe9
        lda #4
        sta pace
        ldx #0
        lda ys                  ; on a ladder it's only up or down
        and #3
        cmp #2
        bne pe6
        lda stick
        and #3
        beq pe5
        jsr climb
        bcs pe8
pe5:    lda stick
        and #12
        jsr go
        jmp pe8
pe6:    lda stick
        and #3
        jsr go
pe8:    ldx #0
        jsr spot
        bcs pe9
        cmp #DARK
        bne pe9
        lda #BRIGHT
        sta MAP,x
        inc lit
        ldx #4                  ; ten for a lamp
        jsr add
        ldy #light - sounds
        jsr sound
pe9:    rts

; One of the wind's moves.
breeze: lda ys,x
        and #3
        cmp #2
        bne br3                 ; it doesn't turn round on a ladder
        jsr spot
        bcs br3
        cmp #BRIGHT
        bne br1
        jsr random              ; sometimes it blows one out
        cmp #64
        bcs br1
        lda playing
        beq br1
        lda #DARK
        sta MAP,x
        dec lit
        lda #230
        sta NOISE
        ldy #out - sounds
        jsr sound
br1:    ldx who
        jsr random
        cmp #110
        bcs br2
        ldy #1                  ; sometimes it takes a ladder, whichever way the lamplighter is
        lda ys,x
        cmp ys
        beq br2
        bcs br1a
        iny
br1a:   tya
        jsr climb
        bcs br4
br2:    lda ways,x              ; back to going along, after a ladder
        and #12
        bne br3
        jsr random
        and #4
        clc
        adc #4
        sta ways,x
br3:    lda ways,x
        jsr go
        bcs br4
        lda ways,x              ; the end of the street: turn round
        eor #12
        sta ways,x
br4:    rts

; What's behind X, and where, or carry if they're between places. (Leaves X in who.)
spot:   stx who
        lda xs,x
        ora ys,x
        lsr
        bcs sp1
        jsr where
        lda MAP,x
        clc
sp1:    rts

; Starts X up (A = 1) or down (2) a ladder, if there's one near enough. Carry if so.
climb:  sta work
        stx who
        lda xs,x
        lsr
        sta col
        jsr rung
        bcs cl2
        ldx who
        lda xs,x
        lsr
        bcc cl1                 ; half way between two places, so either will do
        inc col
        jsr rung
        bcs cl2
cl1:    ldx who
        clc
        rts
cl2:    ldx who
        lda col
        asl
        sta xs,x
        lda work
        sta ways,x
        jmp go
rung:   lda ys,x
        lsr
        tay
        lda work
        lsr
        bcs ru1
        iny
        iny
ru1:    dey
        lda rows,y
        clc
        adc col
        tay
        lda MAP,y
        cmp #LADDER
        beq ru2
        clc
ru2:    rts

; Moves X half a place, the way that A says. Carry if there was room.
go:     lsr
        bcc go1
        dec ys,x
        rts
go1:    lsr
        bcc go2
        inc ys,x
        rts
go2:    lsr
        bcc go3
        lda xs,x
        beq go4
        dec xs,x
        sec
        rts
go3:    lsr
        bcc go5
        lda xs,x
        cmp #42
        bcs go4
        inc xs,x
        sec
go5:    rts
go4:    clc
        rts

; Has the wind caught up with them? Carry if so.
caught: lda calm
        bne ca3
        ldx winds
ca1:    lda xs,x
        sec
        sbc xs
        clc
        adc #1
        cmp #3
        bcs ca2
        lda ys,x
        sec
        sbc ys
        clc
        adc #1
        cmp #3
        bcs ca2
        sec
        rts
ca2:    dex
        bne ca1
ca3:    clc
        rts

; Where on the screen `who` is, in X.
where:  ldx who
        lda ys,x
        lsr
        tay
        lda xs,x
        lsr
        clc
        adc rows,y
        tax
        rts

; Puts back what's behind at X,
behind: ldy MAP,x
        tya
        sta SCREEN,x
        lda inks - HOUSE,y
        cpy #HOUSE
        bcs be1
        lda #1
be1:    sta INK,x
        rts

; and draws the one whose first shape's Y there instead, in the colour in `work`.
place:  stx to
        ldx who
        lda xs,x
        lsr
        bcs pl1
        lda ys,x
        lsr
        bcs pl2
        ldx to
        bcc pl3
pl1:    ldx to
        iny
        jsr pl3
        inx
        bne pl4
pl2:    ldx to
        iny
        iny
        iny
        jsr pl3
        txa
        clc
        adc #22
        tax
pl4:    iny
pl3:    tya
        sta SCREEN,x
        lda work
        sta INK,x
        rts

; How many lives and flares, at the end of the top row.
count:  ldx #2
co1:    lda #SPACE
        cpx lives
        bcs co2
        lda #HEART
co2:    sta SCREEN + 15,x
        lda #SPACE
        cpx flares
        bcs co3
        lda #FLARE
co3:    sta SCREEN + 19,x
        dex
        bpl co1
        rts

; The score's kept on the screen: one more on digit X of it.
add:    inc SCREEN,x
        lda SCREEN,x
        cmp #"9" + 1
        bne ad1
        lda #"0"
        sta SCREEN,x
        dex
        bpl add
ad1:    rts

best:   ldx #0
bs1:    lda SCREEN,x
        cmp SCREEN + 8,x
        bcc bs3
        bne bs2
        inx
        cpx #6
        bne bs1
bs2:    ldx #5
bs4:    lda SCREEN,x
        sta SCREEN + 8,x
        dex
        bpl bs4
bs3:    rts

; A number that's hard to guess, but always the same ones after the same seed.
random: lda seed
        asl
        rol seed+1
        bcc ra1
        eor #$2D
ra1:    sta seed
        eor seed+1
        rts

; Builds the street, which depends on nothing but which one it is.
street:
        lda level
        sta seed
        eor #$5A
        sta seed+1
        ldx #20
mix:    jsr random
        dex
        bne mix
        lda #0
        sta lit
        sta calm
        lda #10
        sta row
st1:    ldy row                 ; the houses, with windows, and the street between them
        lda rows,y
        tax
        lda #21
        sta col
st2:    lda row
        lsr
        lda #SPACE
        bcs st4
        lda #GROUND
        cpy #10
        beq st4
        lda col
        and #3
        cmp #2
        lda #HOUSE
        bcc st4
        lda #WINDOW
st4:    sta MAP,x
        inx
        dec col
        bpl st2
        dec row
        bne st1

        ldy #8                  ; two ladders up to each
        sty row
st5:    lda #1
        jsr side
        lda #11
        jsr side
        dec row
        dec row
        bne st5
        ldy #9                  ; and two lamps on each
        sty row
st6:    lda #1
        jsr lamp
        lda #11
        jsr lamp
        dec row
        dec row
        bpl st6

        ldx #220                ; all of it onto the screen
st7:    jsr st9
        dex
        bne st7
        ldx #21
st8:    lda #GROUND
        sta SCREEN + 220,x
        lda #5
        sta INK + 220,x
        dex
        bpl st8

        lda level               ; two of the wind, then three and four
        lsr
        clc
        adc #2
        cmp #5
        bcc st10
        lda #4
st10:   sta winds
        ldx #4
st11:   txa                     ; which start at the top, and the lamplighter at the bottom
        asl
        asl
        asl
        sta xs,x
        lda #2
        cpx #3
        bcc st12
        lda #6
st12:   sta ys,x
        lda #8
        sta ways,x
        dex
        bpl st11
        lda #18
        sta ys
        lda #20
        sta xs
        lda #1
        sta pace
        sta gust
        rts
st9:    cpx #22                 ; (not the top row, that has the score)
        bcs st13
        rts
st13:   jmp behind

; A place on this row, from A for ten, in X.
any:    sta col
an1:    jsr random
        and #15
        cmp #10
        bcs an1
        adc col
        ldy row
        adc rows,y
        tax
        rts
side:   jsr any
        lda #LADDER
        sta MAP,x
        sta MAP + 22,x
        rts
lamp:   sta work
la1:    lda work
        jsr any
        lda MAP,x
        cmp #SPACE
        bne la1
        lda MAP + 22,x
        cmp #LADDER             ; (they'd hide the top of a ladder)
        beq la1
        lda #DARK
        sta MAP,x
        rts

; The characters: the ROM's letters at twice the height, and then these ones.
make:
        lda #0
        sta from
        sta to
        lda #$80
        sta from+1
        lda #>SHAPES
        sta to+1
        ldx #0
mk1:    lda (from,x)
        ldy #0
        sta (to),y
        iny
        sta (to),y
        inc from
        bne mk2
        inc from+1
mk2:    lda to
        clc
        adc #2
        sta to
        bne mk1
        inc to+1
        lda to+1
        cmp #>(SHAPES + $400)
        bne mk1

        ldx #8 * 16 - 1
mk3:    lda drawings,x
        sta SHAPES + HOUSE * 16,x
        dex
        bpl mk3
        ldx #15                 ; the people, and the halves of them
mk4:    lda standing,x
        sta SHAPES + MAN * 16,x
        lda blowing,x
        sta SHAPES + WIND * 16,x
        lda striding,x
        ldy #0
        jsr halves
        sta SHAPES + (MAN + 1) * 16,x
        tya
        sta SHAPES + (MAN + 2) * 16,x
        lda blowing,x
        jsr halves
        sta SHAPES + (WIND + 1) * 16,x
        tya
        sta SHAPES + (WIND + 2) * 16,x
        lda #0
        sta SHAPES + (MAN + 3) * 16,x
        sta SHAPES + (MAN + 4) * 16,x
        sta SHAPES + (WIND + 3) * 16,x
        sta SHAPES + (WIND + 4) * 16,x
        dex
        bpl mk4
        ldx #7
mk5:    lda standing,x
        sta SHAPES + (MAN + 3) * 16 + 8,x
        lda standing + 8,x
        sta SHAPES + (MAN + 4) * 16,x
        lda blowing,x
        sta SHAPES + (WIND + 3) * 16 + 8,x
        lda blowing + 8,x
        sta SHAPES + (WIND + 4) * 16,x
        dex
        bpl mk5
        rts
; A byte four to the right: what's left of it in A, and what's gone off in Y.
halves: sta work
        asl
        asl
        asl
        asl
        tay
        lda work
        lsr
        lsr
        lsr
        lsr
        rts

rows:   .byte 0, 22, 44, 66, 88, 110, 132, 154, 176, 198, 220
inks:   .byte 2, 7, 4, 0, 7, 2, 7, 5
paint:  .byte 1, 1, 1, 1, 1, 1, 1, 3, 3, 3, 3, 3, 3, 3, 3, 2, 2, 2, 2, 7, 7, 7

status: .screen "000000  000500        "
name:   .screen "     lamplighter      "
press:  .screen "  press fire to play  "

; Pitch, how it changes, and how long.
sounds:
light:  .byte 210, 4, 8
out:    .byte 200, 253, 10
burn:   .byte 160, 9, 24
fall:   .byte 250, 254, 40
rise:   .byte 180, 7, 48

drawings:
        .byte %11111111, %11111111, %00000000, %11011111, %11011111, %00000000, %11111011, %11111011    ; house
        .byte %00000000, %11011111, %11011111, %00000000, %11111011, %11111011, %00000000, %00000000
        .byte %00000000, %00000000, %00000000, %01111110, %01000010, %01011010, %01011010, %01000010    ; window
        .byte %01111110, %01011010, %01011010, %01011010, %01000010, %01111110, %00000000, %00000000
        .byte %11000011, %11000011, %11111111, %11111111, %11000011, %11000011, %11000011, %11111111    ; ladder
        .byte %11111111, %11000011, %11000011, %11000011, %11111111, %11111111, %11000011, %11000011
        .byte %00011000, %00111100, %01000010, %01000010, %01000010, %01000010, %00111100, %00011000    ; unlit
        .byte %00011000, %00011000, %00011000, %00011000, %00011000, %00011000, %00111100, %01111110
        .byte %10011001, %00111100, %01111110, %11111111, %11111111, %01111110, %00111100, %10011001    ; lit
        .byte %00011000, %00011000, %00011000, %00011000, %00011000, %00011000, %00111100, %01111110
        .byte 0, 0, 0, %01100110, %11111111, %11111111, %11111111, %11111111                            ; heart
        .byte %01111110, %01111110, %00111100, %00111100, %00011000, %00011000, 0, 0
        .byte 0, 0, %00010000, %01010100, %00111000, %11111110, %00111000, %01010100                    ; flare
        .byte %00010000, %00010000, %00010000, %00010000, %00010000, %00010000, 0, 0
        .byte %11111111, %11111111, %01110111, %00100010, %10001000, %00000000, %00100010, %00000000    ; ground
        .byte %00001000, 0, 0, 0, 0, 0, 0, 0

standing:
        .byte %00111100, %00111100, %01111110, %00111100, %00111100, %00011000, %01111110, %11111111
        .byte %10111101, %10111101, %10111101, %00111100, %00100100, %00100100, %00100100, %01100110
striding:
        .byte %00111100, %00111100, %01111110, %00111100, %00111100, %00011000, %00111100, %01111110
        .byte %11111111, %10111101, %00111100, %00111100, %01100110, %01000010, %11000011, %10000001
blowing:
        .byte 0, %00111100, %01111110, %11000011, %10000001, %00111101, %01100101, %01001101
        .byte %01111001, %00000011, %11111110, %01111100, %00000000, %11011010, %01100110, 0
