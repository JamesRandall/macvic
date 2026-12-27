; Two tunes at once and a drum, from tables. The program that includes this says where they are and how long:
; `bassline`, `melody` and `drums`, a byte for each step and 0 for a rest, STEPS of them, and TEMPO frames to a step.
; Call music sixty (or fifty) times a second. An arpeggio on the alto goes round the three notes of `chords`.

beat    = $20
step    = $21
turn    = $22
hush    = $23

music_start:
        lda #0
        sta step
        sta turn
        lda #1
        sta beat
        rts

music:
        dec beat
        bne held
        lda #TEMPO
        sta beat
        ldx step
        lda bassline,x
        beq same                ; a rest on the bass lets the last note ring
        sta BASS
same:   lda melody,x
        beq rest
        sta SOPRANO
rest:   lda drums,x
        sta NOISE
        inx
        cpx #STEPS
        bne more
        ldx #0
more:   stx step
held:
        lda beat                ; the drum's short, and there's a breath before each note
        cmp #TEMPO - 2
        bne ring
        lda #0
        sta NOISE
ring:   cmp #1
        bne chord
        lda #0
        sta SOPRANO

chord:  lda step                ; a different chord every sixteen steps
        lsr
        lsr
        lsr
        lsr
        sta hush
        asl
        adc hush
        adc turn
        tax
        lda chords,x
        sta ALTO
        ldx turn
        inx
        cpx #3
        bne round
        ldx #0
round:  stx turn
        rts
