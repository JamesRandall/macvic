; The KERNAL for MacVic: the other half of a VIC-20’s ROM, the screen editor, keyboard, clock, serial bus, tape
; and files, that’s free to share.
;
; It was written for MacVic from what’s published about the machine: the KERNAL’s calls and page zero as the
; Programmer’s Reference Guide gives them, lists of where programs expect to find things, and how the tape and
; the serial bus carry their signals. Commodore’s ROM was never looked at, so what’s between the places that are
; known isn’t the same, byte for byte or cycle for cycle.
;
; What it doesn’t do: RS-232 (device 2 isn’t there), and running its tape routines in the background.
;
; Copyright (c) 2026 the MacVic authors. GNU General Public License, version 3 or later.

; Page zero, and the pages after it.
status  = $90
stopkey = $91                   ; the keyboard’s column with STOP in it, as it was a moment ago
verck   = $93                   ; 0 for LOAD, 1 for VERIFY
c3po    = $94                   ; bit 7: there’s a byte waiting to go down the serial bus
bsour   = $95                   ; and it’s this
ldtnd   = $98                   ; files open
dfltn   = $99                   ; where input’s from
dflto   = $9A                   ; where output goes
prty    = $9B
tape_a  = $9C                   ; the tape’s: a pulse, for comparing
errs    = $9E                   ; and whether anything’s gone wrong
good    = $9F                   ; the last block’s first copy was fine, so there’s no need for its second
msgflg  = $9D
clock   = $A0
eoi     = $A3                   ; bit 7: the byte going is the last
bits    = $A5
inbyte  = $A4
bufpt   = $A6                   ; how far into the tape’s buffer
sum     = $A7
copy    = $A8
th1     = $A9                   ; pulses longer than this are middling
th2     = $AA                   ; and than this, long
span    = $AB
sal     = $AC
eal     = $AE
tape1   = $B2
last    = $B4                   ; the time of the last pulse
now     = $B6
fnlen   = $B7
la      = $B8
sa      = $B9
fa      = $BA
fnadr   = $BB
byte    = $BD
cas1    = $C0                   ; the program has the motor, not the interrupt
stal    = $C1
memuss  = $C3
lstx    = $C5
ndx     = $C6
rvs     = $C7
indx    = $C8                   ; where the line being read ends
lxsp    = $C9                   ; and where it began: its row, then its column
sfdx    = $CB
blnsw   = $CC
blnct   = $CD
gdbln   = $CE
blnon   = $CF
crsw    = $D0                   ; a line’s being read
pnt     = $D1
pntr    = $D3
qtsw    = $D4
lnmx    = $D5
tblx    = $D6
data    = $D7
insrt   = $D8
ldtb1   = $D9                   ; for each row, the page it’s in, and bit 7 if it starts a line
user    = $F3
keytab  = $F5
tmp     = $F7                   ; (RS-232’s, and it isn’t here)
tmp2    = $F8
from    = $F9

lat     = $0259
fat     = $0263
sat     = $026D
keyd    = $0277
memstr  = $0281
memsiz  = $0283
timout  = $0285
color   = $0286
gdcol   = $0287
hibase  = $0288
xmax    = $0289
rptflg  = $028A
kount   = $028B
delay   = $028C
shflag  = $028D
lstshf  = $028E
keylog  = $028F
mode    = $0291
autodn  = $0292
vectors = $0314

columns = 22
rows    = 23

; ----- After the end of BASIC -----
        .org $E4A0
; The serial bus. A line’s high when nobody’s holding it down.
datahi: lda $912C
        and #$DF
        sta $912C
        rts
        .org $E4A9
datalo: lda $912C
        ora #$20
        sta $912C
        rts
        .org $E4B2
serin:  lda $911F               ; CLK in carry, then DATA in bit 0
        cmp $911F
        bne serin
        lsr
        rts
; Whether the machine’s a PAL one, whose picture has more lines: carry, if so.
ispal:  ldx #7
palw:   lda $9004
        cmp #$88
        bcs palyes
        dey
        bne palw
        dex
        bpl palw
        clc
palyes: rts
; The memory’s pages, tried without spoiling them: carry clear if (sal) has some.
isram:  ldy #0
        lda (sal),y
        tax
        lda #$55
        jsr isram1
        bne isno
        lda #$AA
        jsr isram1
        bne isno
        txa
        sta (sal),y
        clc
        rts
isno:   txa
        sta (sal),y
        sec
        rts
isram1: sta (sal),y
        eor (sal),y
        rts

; ----- The screen editor -----
        .org $E500
iobase: ldx #$10
        ldy #$91
        rts
        .org $E505
screen: ldx #columns
        ldy #rows
        rts
        .org $E50A
plot:   bcs plotr
        stx tblx
        sty pntr
        jsr setpnt
plotr:  ldx tblx
        ldy pntr
        rts
        .org $E518
cint1:  jsr vicset
        jsr devs
        lda #0
        sta mode
        sta blnon
        sta ndx
        sta autodn
        sta rptflg
        lda #<shifts
        sta keylog
        lda #>shifts
        sta keylog+1
        lda #10
        sta xmax
        sta delay
        lda #6
        sta color
        lda #4
        sta kount
        lda #12
        sta blnct
        sta blnsw
        jmp cint2
        .org $E55F
clear:  ldx #rows
        lda #$80                ; (one after the last, so that every line ends)
        bne cl2
cl1:    jsr rowpage
cl2:    sta ldtb1,x
        dex
        bpl cl1
        ldx #rows-1
cl3:    jsr clrln
        dex
        bpl cl3
        .org $E581
home:   ldy #0
        sty pntr
        sty tblx
        .org $E587
; Finds the line that the cursor’s in, and makes its column count from the start of that.
setpnt: ldx tblx
        lda pntr
sp1:    ldy ldtb1,x
        bmi sp2
        clc
        adc #columns
        dex
        bpl sp1
        inx
sp2:    sta pntr
; And just finds the line, and how long it is.
findln: ldx tblx
fl1:    lda ldtb1,x
        bmi fl2
        dex
        bne fl1
fl2:    jsr setrow
        lda #columns-1
fl3:    inx
        ldy ldtb1,x
        bmi fl4
        clc
        adc #columns
        bne fl3
fl4:    sta lnmx
        jmp scolor

        .org $E5BB
; The VIC-I as it is at first, and output to the screen, from the keyboard.
        jsr devs
vicset: ldx #16
vs1:    lda tvic-1,x
        sta $8FFF,x
        dex
        bne vs1
        jmp vicfit
        .org $E5CF
getkb:  ldy keyd                ; a key from the buffer
        ldx #0
gk1:    lda keyd+1,x
        sta keyd,x
        inx
        cpx ndx
        bne gk1
        dec ndx
        tya
        cli
        clc
        rts
        .org $E5E5
; A line from the keyboard: whatever’s typed is shown, until RETURN.
kbshow: jsr prt
kbline: lda ndx
        sta blnsw               ; a cursor, while there’s nothing to do
        sta autodn
        beq kbline
        sei
        jsr curoff
        jsr getkb
        cmp #$83                ; SHIFT and STOP: LOAD and RUN
        bne kb2
        sei
        ldx #9
        stx ndx
kb1:    lda runtb-1,x
        sta keyd-1,x
        dex
        bne kb1
        cli
        beq kbline
kb2:    cmp #13
        bne kbshow
; What’s on the line now is what’s been typed, but for the spaces at its end.
        ldy lnmx
        sty crsw
kb3:    lda (pnt),y
        cmp #32
        bne kb4
        dey
        bpl kb3
kb4:    iny
        sty indx
        ldy #0
        sty autodn
        sty pntr
        sty qtsw
        lda lxsp                ; it’s from where it began, if it’s still on that line
        bmi kb5
        jsr lstart
        cpx tmp
        bne kb5
        lda lxsp+1
        sta pntr
        cmp indx
        bcc kb5
        bcs kbend
        .org $E64F
; The next byte of a line on the screen, or of one from the keyboard.
inscr:  tya
        pha
        txa
        pha
        lda crsw
        beq kbline
kb5:    ldy pntr
        cpy indx
        bcs kbend
        lda (pnt),y
        inc pntr
        jsr unscr
        jsr quote
        jmp kbret
kbend:  lda #0
        sta crsw
        sta qtsw
        lda #13
kbret:  sta data
        pla
        tax
        pla
        tay
        lda data
        clc
        rts
; From the screen’s codes to PETSCII.
unscr:  sta data
        and #$7F
        ldx qtsw                ; reversed, between quotes: it’s a control
        beq un1
        bit data
        bpl un1
        cmp #$20
        bcc un9
        cmp #$40
        bcc un1
        cmp #$60
        bcs un1
        and #$1F
        ora #$80
un9:    rts
un1:    cmp #$20
        bcc un2
        cmp #$40
        bcc un9
        cmp #$60
        bcs un2
        ora #$80
        rts
un2:    clc
        adc #$40
        rts
        .org $E6B8
quote:  cmp #$22
        bne qt1
        lda qtsw
        eor #1
        sta qtsw
        lda #$22
qt1:    rts
        .org $E6C5
; Puts A on the screen, as its codes go, and moves on.
putc:   ldx rvs
        beq pc1
putrv:  ora #$80
pc1:    ldx insrt
        beq pc2
        dec insrt
pc2:    ldx color
        ldy pntr
        jsr dspp
        jsr advnc
; The end of printing.
prtend: pla
        tay
        lda insrt
        beq pe1
        lsr qtsw
pe1:    pla
        tax
        pla
        clc
        rts
        .org $E6EA
; On to the next place, making the line longer if there’s none.
advnc:  ldy pntr
        cpy lnmx
        bcs ad2
        inc pntr
        lda pntr
        cmp #columns
        beq ad1
        cmp #2*columns
        beq ad1
        cmp #3*columns
        bne ad9
ad1:    inc tblx
ad9:    rts
ad2:    cpy #4*columns-1
        bcc ad3
        jmp nxln
ad3:    inc pntr
        jmp longer
        .org $E719
; Back over the edge of a line, onto the end of the one above.
bkln:   ldx tblx
        bne bk1
        stx pntr
        pla
        pla
        jmp prtend
bk1:    dec tblx
        lda #columns-1
        sta pntr
        jmp setpnt
        .org $E742
prt:    pha
        sta data
        txa
        pha
        tya
        pha
        lda #0
        sta crsw
        ldy pntr
        lda data
        bpl pr0
        jmp high
pr0:    cmp #13
        bne pr1
        jmp cret
pr1:    cmp #32
        bcc ctl
        cmp #96
        bcc pr2
        and #$DF
        bne pr3
pr2:    and #$3F
pr3:    jsr quote2
        jmp putc
; The ones that do things, which after a quote are only shown.
ctl:    ldx insrt
        beq ct1
        jmp putrv
ct1:    cmp #$14
        bne ct4
        tya                     ; DEL
        bne ct2
        jsr bkln
        jmp ct3
ct2:    jsr back
ct3:    jsr delch
        jmp prtend
ct4:    ldx qtsw
        beq ct5
        jmp putrv
ct5:    cmp #$12
        bne ct6
        sta rvs
ct6:    cmp #$13
        bne ct7
        jsr home
        jmp prtend
ct7:    cmp #$1D
        bne ct8
        jsr right
        jmp prtend
ct8:    cmp #$11
        bne ct9
        jsr down
        jmp prtend
ct9:    jsr colour
        jsr lower
        jmp prtend
; From $80 up.
high:   and #$7F
        cmp #$7F
        bne hi1
        lda #$5E                ; (pi)
hi1:    cmp #$20
        bcc hi2
        ora #$40
        jmp putc
hi2:    cmp #13
        bne hi3
        jmp cret
hi3:    cmp #$14
        bne hi4
        jsr insch               ; INST
        jmp prtend
hi4:    ldx qtsw
        bne hi5
        ldx insrt
        beq hi6
hi5:    ora #$40
        jmp putrv
hi6:    cmp #$11
        bne hi7
        jsr up
hi7:    cmp #$12
        bne hi8
        ldx #0
        stx rvs
hi8:    cmp #$1D
        bne hi9
        jsr left
        jmp prtend
hi9:    cmp #$13
        bne hi10
        jsr clear
        jmp prtend
hi10:   ora #$80
        jsr colour
        jsr upper
        jmp prtend
quote2: cmp #$22
        bne q21
        jsr quote
q21:    rts

; One back on the same line.
back:   dec pntr
        lda pntr
        cmp #columns-1
        beq bc1
        cmp #2*columns-1
        beq bc1
        cmp #3*columns-1
        bne bc2
bc1:    dec tblx
bc2:    rts
left:   ldy pntr
        bne back
        jmp bkln
right:  ldy pntr
        cpy lnmx
        bcs rt1
        jmp advnc
rt1:    jmp nxln
; Up and down a row, wherever its line begins.
up:     ldx tblx
        beq up2
        lda pntr
        sec
        sbc #columns
        bcs up1
        adc #columns
up1:    dec tblx
        ldy ldtb1,x
        bmi up3
        sta pntr                ; (in the same line)
up2:    lda #$11
        rts
up3:    sta pntr
        jsr setpnt
        lda #$11
        rts
down:   lda pntr
dn1:    cmp #columns
        bcc dn2
        sbc #columns
        bcs dn1
dn2:    sta pntr
        ldx tblx
        inx
        cpx #rows
        bcc dn3
        jsr scrol
        ldx tblx
        inx
dn3:    stx tblx
        jmp setpnt

        .org $E8C3
; To the start of the line after this.
nxln:   jsr findln              ; (which leaves the row after it in X)
        cpx #rows
        bcc nx1
        jsr scrol
        jmp nxln
nx1:    stx tblx
        jmp col0
        .org $E8D8
cret:   lda #0
        sta insrt
        sta rvs
        sta qtsw
        jsr nxln
        jmp prtend
        .org $E912
; Is it a colour?
colour: ldx #7
co1:    cmp ctable,x
        beq co2
        dex
        bpl co1
        rts
co2:    stx color
        rts
        .org $E921
ctable: .byte $90,$05,$1C,$9F,$9C,$1E,$1F,$9E

; Which letters, and whether SHIFT and the Commodore key change them.
lower:  cmp #14
        bne lo1
        lda $9005
        ora #2
        sta $9005
        rts
lo1:    cmp #8
        bne lo2
        lda #$80
        sta mode
lo2:    cmp #9
        bne lo3
        lda #0
        sta mode
lo3:    rts
upper:  cmp #$8E
        bne lo3
        lda $9005
        and #$FD
        sta $9005
        rts
; Where the line that lxsp’s row is in begins: X, and the cursor’s in tmp.
lstart: ldx tblx
        jsr ls1
        stx tmp
        ldx lxsp
ls1:    lda ldtb1,x
        bmi ls2
        dex
        bne ls1
ls2:    rts

        .org $E975
; Up a line: a whole one, so a long one takes all its rows.
scrol:  lda sal
        pha
        lda sal+1
        pha
        lda eal
        pha
        lda eal+1
        pha
sc1:    ldx #0
        dec tblx
        dec lxsp
sc2:    jsr setrow
        cpx #rows-1
        bcs sc3
        lda edflow+1,x
        sta sal
        lda ldtb1+1,x
        jsr movlin
        inx
        bne sc2
sc3:    jsr clrln
        ldx #0
sc4:    lda ldtb1,x             ; the marks for where lines start go up too
        and #$7F
        ldy ldtb1+1,x
        bpl sc5
        ora #$80
sc5:    sta ldtb1,x
        inx
        cpx #rows
        bne sc4
        lda ldtb1+rows-1
        ora #$80
        sta ldtb1+rows-1
        lda ldtb1
        bpl sc1
        lda shflag              ; CTRL slows it down
        cmp #4
        bne sc7
        ldy #0
sc6:    nop
        dex
        bne sc6
        dey
        bne sc6
sc7:    ldx tblx
        pla
        sta eal+1
        pla
        sta eal
        pla
        sta sal+1
        pla
        sta sal
        rts

        .org $E9EE
; An empty row at X, by moving those from it down.
openln: lda sal
        pha
        lda sal+1
        pha
        lda eal
        pha
        lda eal+1
        pha
        stx tmp2
        ldx #rows-1
op1:    cpx tmp2
        beq op3
        jsr setrow
        lda edflow-1,x
        sta sal
        lda ldtb1-1,x
        jsr movlin
        lda ldtb1,x
        and #$7F
        ldy ldtb1-1,x
        bpl op2
        ora #$80
op2:    sta ldtb1,x
        dex
        bne op1
op3:    jsr clrln
        lda ldtb1,x
        ora #$80
        sta ldtb1,x
        bne sc7

        .org $EA56
; A row from A’s page, and sal, to where pnt is; with its colours.
movlin: and #3
        ora hibase
        sta sal+1
        jsr tofrom
        ldy #columns-1
mv1:    lda (sal),y
        sta (pnt),y
        lda (eal),y
        sta (user),y
        dey
        bpl mv1
        rts
        .org $EA6E
; The colours for both.
tofrom: jsr scolor
        lda sal
        sta eal
        lda sal+1
        and #3
        ora #$94
        sta eal+1
        rts
        .org $EA7E
setrow: lda edflow,x
        sta pnt
        lda ldtb1,x
        and #3
        ora hibase
        sta pnt+1
        rts
        .org $EA8D
clrln:  jsr setrow
        jsr scolor
        jmp clr2
        .org $EAA1
; A at the cursor in colour X, which it’ll blink soon.
dspp:   pha
        lda #2
        sta blnct
        pla
        ldy pntr
        sta (pnt),y
        txa
        sta (user),y
        rts
        .org $EAB2
scolor: lda pnt
        sta user
        lda pnt+1
        and #3
        ora #$94
        sta user+1
        rts

; ----- Sixty times a second -----
        .org $EABF
irq:    jsr $FFEA
        lda blnsw
        bne ir2
        dec blnct
        bne ir2
        lda #20
        sta blnct
        jsr blink
ir2:    jmp motor
; The tape’s motor goes when its keys are down, unless a program has it.
ir3:    lda cas1
        bne ir5
        lda $911C
        and #$FD
        bne ir4
ir5a:   lda #0
        sta cas1
        lda $911C
        ora #2
ir4:    sta $911C
ir5:    jmp irkeys
        .org $EB12
irkeys: jsr scnkey
        .org $EB15
        bit $9124
        .org $EB18
        pla
        tay
        pla
        tax
        pla
        rti

        .org $EB1E
; Looks at the keyboard.
scnkey: lda #0
        sta shflag
        ldy #64
        sty sfdx
        sta $9120               ; is there anything at all?
        ldx $9121
        inx
        beq sk7
        lda #<normal
        sta keytab
        lda #>normal
        sta keytab+1
        ldy #0
        lda #$FE
sk1:    sta $9120
        pha
sk2:    lda $9121
        cmp $9121
        bne sk2
        ldx #8
sk3:    lsr
        bcs sk5
        pha
        lda (keytab),y
        cmp #5
        bcs sk4
        cmp #3                  ; (which is STOP, a key like the rest)
        beq sk4
        ora shflag
        sta shflag
        bpl sk4b
sk4:    sty sfdx
sk4b:   pla
sk5:    iny
        dex
        bne sk3
        pla
        sec
        rol
        cpy #64
        bne sk1
sk7:    jmp (keylog)
        .org $EB71
; Which of the tables, and then whether the key’s a new one, or has been down long enough to come again.
shifts: ldx shflag
        cpx #3                  ; SHIFT and the Commodore key: the other letters
        bne sh1
        cpx lstshf
        beq sh4
        lda mode
        bmi sh4
        lda $9005
        eor #2
        sta $9005
        jmp sh4
sh1:    txa
        cmp #4
        bcc sh2
        lda #3
sh2:    asl
        tax
        lda tables,x
        sta keytab
        lda tables+1,x
        sta keytab+1
sh4:    ldy sfdx
        lda (keytab),y
        tax
        cpy lstx
        beq sh5
        ldy #16
        sty delay
        bne sh8
sh5:    bit rptflg
        bmi sh6
        bvs sh9
        and #$7F                ; only the cursor, the space bar and DEL do, unless told
        cmp #$14
        beq sh6
        cmp #$20
        beq sh6
        cmp #$1D
        beq sh6
        cmp #$11
        bne sh9
sh6:    ldy delay
        beq sh7
        dec delay
        bne sh9
sh7:    dec kount
        bne sh9
        ldy #4
        sty kount
        ldy ndx
        dey
        bpl sh9
sh8:    ldy sfdx
        sty lstx
        ldy shflag
        sty lstshf
        cpx #$FF
        beq sh10
        txa
        ldx ndx
        cpx xmax
        bcs sh10
        sta keyd,x
        inx
        stx ndx
        jmp sh10
sh9:    ldy shflag
        sty lstshf
        lda sfdx
        sta lstx
sh10:   lda #$F7                ; the column that has STOP in it, for UDTIM
        sta $9120
        rts

; More of the editor.
col0:   lda #0
        sta pntr
        jmp findln
clr2:   ldy #columns-1
cn1:    lda #32
        sta (pnt),y
        lda color
        sta (user),y
        dey
        bpl cn1
        rts
cint2:  lda #$FF                ; (no line’s being read)
        sta lxsp
        jmp clear
; The page of the row at X, marked as the start of a line. (edflow counts 22 at a time, so it’s past 255 from row 12.)
rowpage: lda hibase
        cpx #12
        bcc rp1
        adc #0
rp1:    ora #$80
        rts
devs:   lda #3
        sta dflto
        lda #0
        sta dfltn
        rts

        .org $EC46
tables: .word normal,shifted,logo,ctrl
        .org $EC5E
normal: .byte "13579+",$5C,$14
        .byte $5F,"WRYIP*",13
        .byte 4,"ADGJL;",$1D
        .byte 3,1,"XVN,/",$11
        .byte " ZCBM.",1,$85
        .byte 2,"SFHK:=",$86
        .byte "QETUO@",$5E,$87
        .byte "24680-",$13,$88
        .byte $FF
        .org $EC9F
shifted: .byte "!#%'",")",$DB,$A9,$94
        .byte $5F,$D7,$D2,$D9,$C9,$D0,$C0,$8D
        .byte 4,$C1,$C4,$C7,$CA,$CC,"]",$9D
        .byte $83,1,$D8,$D6,$CE,"<?",$91
        .byte $A0,$DA,$C3,$C2,$CD,">",1,$89
        .byte 2,$D3,$C6,$C8,$CB,"[=",$8A
        .byte $D1,$C5,$D4,$D5,$CF,$BA,$DE,$8B
        .byte $22,"$&(0",$DD,$93,$8C
        .byte $FF
        .org $ECE0
logo:   .byte "!#%'",")",$A6,$A8,$94
        .byte $5F,$B3,$B2,$B7,$A2,$AF,$DF,$8D
        .byte 4,$B0,$AC,$A5,$B5,$B6,"]",$9D
        .byte $83,1,$BD,$BE,$AA,"<?",$91
        .byte $A0,$AD,$BC,$BF,$A7,">",1,$89
        .byte 2,$AE,$BB,$B4,$A1,"[=",$8A
        .byte $AB,$B1,$A3,$B8,$B9,$A4,$DE,$8B
        .byte $22,"$&(0",$DC,$93,$8C
        .byte $FF
; Takes the cursor off, and puts back what was under it.
curoff: lda blnon
        beq cu1
        lda gdbln
        ldx gdcol
        ldy #0
        sty blnon
        ldy pntr
        sta (pnt),y
        txa
        sta (user),y
cu1:    rts
blink:  lda blnon
        bne curoff
        inc blnon
        jsr scolor
        ldy pntr
        lda (user),y
        sta gdcol
        lda (pnt),y
        sta gdbln
        eor #$80
        sta (pnt),y
        lda color
        sta (user),y
        rts
motor:  lda $911F
        and #$40
        bne ir5b
        jmp ir3
ir5b:   jmp ir5a
; A longer line, with a row that’s empty for its next.
longer: ldx tblx
        cpx #rows-1
        bcc lg1
        jsr scrol
        ldx tblx
lg1:    inx
        jsr openln
        ldx tmp2
        stx tblx
        lda ldtb1,x
        and #$7F
        sta ldtb1,x
        jmp findln
        .org $EDA3
ctrl:   .byte $90,$1C,$9C,$1F,$12,$FF,$1C,$14
        .byte 6,$17,$12,$19,9,$10,$FF,13
        .byte 4,1,4,7,10,12,$1D,$1D
        .byte 3,1,$18,$16,14,$FF,$FF,$11
        .byte " ",$1A,3,2,13,$FF,1,$85
        .byte 2,$13,6,8,11,$1B,$1F,$86
        .byte $11,5,$14,$15,15,0,$1E,$87
        .byte 5,$9F,$1E,$9E,$92,$FF,$13,$88
        .org $EDE3
        .byte $FF
; The VIC-I at first: a PAL one, with its screen at $1E00.
        .org $EDE4
tvic:   .byte 12,38,$96,$2E,0,$F0,0,0,0,0,0,0,0,0,0,$1B
        .org $EDF4
runtb:  .byte "LOAD",13,"RUN",13
        .org $EDFD
edflow: .byte 0,22,44,66,88,110,132,154,176,198,220,242
        .byte 8,30,52,74,96,118,140,162,184,206,228

; ----- The serial bus -----
        .org $EE14
talk:   ora #$40
        .byte $2C
        .org $EE17
listen: ora #$20
        pha
        bit c3po                ; the byte that’s been waiting is the last
        bpl li1
        sec
        ror eoi
        jsr isour
        lsr c3po
        lsr eoi
li1:    pla
        sta bsour
        sei
        jsr datahi
        lda $911F               ; ATN
        ora #$80
        sta $911F
isoura: sei
        jsr clklo
        jsr datahi
        jsr delay1
        jmp isour
        .org $EE49
; Sends the byte in bsour.
isour:  sei
        jsr datahi
        jsr serin
        lsr
        bcs nodev               ; nobody’s holding DATA down, so nobody’s there
        jsr clkhi
        bit eoi
        bpl is3
is1:    jsr serin
        lsr
        bcc is1
is2:    jsr serin
        lsr
        bcs is2
is3:    jsr serin
        lsr
        bcc is3
        jsr clklo
        lda #8
        sta bits
is4:    lsr bsour
        bcs is5
        jsr datalo
        bne is6
is5:    jsr datahi
is6:    jsr clkhi
        nop
        nop
        nop
        nop
        jsr clklo
        jsr datahi
        dec bits
        bne is4
        lda #4                  ; it has a millisecond to say it’s had it
        sta $9129
is7:    lda $912D
        and #$20
        bne late
        jsr serin
        lsr
        bcs is7
        cli
        rts
        .org $EEB4
nodev:  lda #$80
        .byte $2C
late:   lda #3
        jsr orst
        jmp gone
        .org $EEC0
second: sta bsour
        jsr isoura
        .org $EEC5
atnoff: lda $911F
        and #$7F
        sta $911F
        rts
        .org $EECE
tksa:   sta bsour
        jsr isoura
        .org $EED3
tkatn:  sei                     ; and now it’s the drive’s turn to talk
        jsr datalo
        jsr atnoff
        jsr clkhi
        jmp tkwait
        .org $EEE4
ciout:  bit c3po
        bmi ci1
        sec
        ror c3po
        bne ci2
ci1:    pha
        jsr isour
        pla
ci2:    sta bsour
        clc
        rts
        .org $EEF6
untlk:  sei
        lda #$5F
        jsr listen+2            ; (the ORA’s done already)
        jmp unl2
        .org $EF04
unlsn:  lda #$3F
        jsr listen+2
        jmp unl2
        .org $EF19
acptr:  sei
        lda #0
        sta bits
        jsr clkhi
ac1:    jsr serin
        bcc ac1
        jsr datahi
ac2:    lda #1                  ; a quarter of a millisecond, or it’s the last one
        sta $9129
ac3:    lda $912D
        and #$20
        bne ac4
        jsr serin
        bcs ac3
        bcc ac6
ac4:    lda bits
        beq ac5
        lda #2
        jmp acerr
ac5:    jsr datalo
        lda #10
        jsr pause
        jsr datahi
        lda #$40
        jsr orst
        inc bits
        bne ac2
ac6:    lda #8
        sta bits
ac7:    jsr serin
        bcc ac7
        lsr                     ; (DATA)
        ror inbyte
ac8:    jsr serin
        bcs ac8
        dec bits
        bne ac7
        jsr datalo
        bit status
        bvc ac9
        jsr letgo2
ac9:    lda inbyte
        cli
        clc
        rts
        .org $EF84
clkhi:  lda $912C
        and #$FD
        sta $912C
        rts
        .org $EF8D
clklo:  lda $912C
        ora #2
        sta $912C
        rts
        .org $EF96
delay1: lda #0
pause:  sec
pa1:    sbc #1
        bne pa1
        rts

        .org $EFA3
unl2:   jsr atnoff
letgo2: lda #14
        jsr pause
letgo:  jsr clkhi
        jmp datahi
tkwait: lda #0                  ; for a second and a half, and then it’s not going to
        sta bits
        sta sum
tk1:    jsr serin
        bcc tk2
        inc bits
        bne tk1
        inc sum
        bne tk1
        jmp nodev
tk2:    cli
        rts
gone:   cli
        jsr atnoff
        jmp letgo
acerr:  jsr orst
        jsr letgo
        lda #0
        cli
        sec
        rts
; Shifts what’s after the cursor back a place.
delch:  ldy pntr
de1:    cpy lnmx
        bcs de2
        iny
        lda (pnt),y
        pha
        lda (user),y
        tax
        pla
        dey
        sta (pnt),y
        txa
        sta (user),y
        iny
        bne de1
de2:    lda #32
        sta (pnt),y
        lda color
        sta (user),y
        rts
; And on a place, if there’s room.
insch:  ldy lnmx
        lda (pnt),y
        cmp #32
        beq in1
        cpy #4*columns-1
        bcs in9
        lda tblx                ; the line gets a row more, but the cursor stays where it is
        pha
        lda pntr
        pha
        jsr findln
        dex
        stx tblx
        stx from
        jsr longer
        pla
        sta pntr
        pla
        clc
        adc tblx                ; (less any that it scrolled)
        clc
        sbc from
        sta tblx
        jsr findln
        ldy lnmx
in1:    cpy pntr
        beq in2
        dey
        lda (user),y
        tax
        lda (pnt),y
        iny
        sta (pnt),y
        txa
        sta (user),y
        dey
        jmp in1
in2:    lda #32
        sta (pnt),y
        lda color
        sta (user),y
        inc insrt
in9:    rts
; The VIC-I’s screen where there’s memory for it, and the picture in the middle on an NTSC machine.
vicfit: jsr ispal
        bcs vf1
        lda #5
        sta $9000
        lda #25
        sta $9001
vf1:    lda hibase
        lsr
        lsr
        and #7
        ora #8
        asl
        asl
        asl
        asl
        sta $9005
        lda hibase
        lsr
        and #1
        lsr
        ror
        ora #columns
        sta $9002
        rts

; Files on tape: OPEN, a byte in, a byte out, and CLOSE.
tpopen: lda #0
        sta status
        lda sa
        and #15
        bne to3
        jsr play
        jsr search
to1:    lda fnlen
        beq to2
        jsr fndhdr
        jmp to2b
to2:    jsr anyhdr
to2b:   bcc to5
        jmp tl9
to5:
        ldy #0
        lda (tape1),y
        cmp #4
        bne to1
        lda #191
        bne to4
to3:    jsr record
        lda #4
        jsr header
        lda #2
        ldy #0
        sta (tape1),y
        tya
to4:    sta bufpt
        clc
        rts
tpin:   sty tmp2
        jsr tpin1
        ldy tmp2
        rts
tpin1:  txa
        pha
        jsr tpnext
        bcs ti9
        pha
        jsr tppeek              ; a 0 after it says it’s the last
        bcs ti8
        bne ti5
        lda #$40
        jsr orst
ti5:    pla
        sta data
        pla
        tax
        lda data
        clc
        rts
ti8:    pla
ti9:    pla
        tax
        lda #0
        sec
        rts
tppeek: ldy bufpt
        iny
        cpy #192
        bcs tn1
        lda (tape1),y
        clc
        rts
tpnext: jsr tppeek
        bcs tn9
        inc bufpt
        cmp #0                  ; (nothing changes, but the flags)
        clc
tn9:    rts
tn1:    jsr tpbuf
        jsr readfb
        bcs tn9
        lda #0
        sta bufpt
        beq tppeek
tpout:  sta data
        pha
        txa
        pha
        tya
        pha
        inc bufpt
        ldy bufpt
        cpy #192
        bcc tq1
        jsr flush
        ldy #1
        sty bufpt
tq1:    lda data
        sta (tape1),y
        pla
        tay
        pla
        tax
        pla
        clc
        rts
flush:  lda data
        pha
        jsr tpbuf
        lda #$1A
        jsr writbl
        pla
        sta data
        rts
tpclose: lda sa
        and #15
        beq tc9
        lda #0
        jsr tpout
        jsr flush
        lda sa
        and #2
        beq tc9
        lda #5
        jsr header
tc9:    clc
        rts
; A block that isn’t a header: from its first copy.
readfb: tsx
        stx stack
        jsr begin
rf1:    lda #0
        sta good
        jsr findbl
        bit copy
        bpl rf1
        jsr re2
        bcs rf2
        beq rf2
        lda #$60
        jsr orst
        clc
rf2:    rts

; ----- What it says -----
        .org $F174
m_io    = 0
        .byte 13,"I/O ERROR ",$A3
m_srch  = * - $F174
        .byte 13,"SEARCHING",$A0
m_for   = * - $F174
        .byte "FOR",$A0
m_play  = * - $F174
        .byte 13,"PRESS PLAY ON TAP",$C5
m_rec   = * - $F174
        .byte "PRESS RECORD & PLAY ON TAP",$C5
m_load  = * - $F174
        .byte 13,"LOADIN",$C7
m_save  = * - $F174
        .byte 13,"SAVING",$A0
m_vfy   = * - $F174
        .byte 13,"VERIFYIN",$C7
m_found = * - $F174
        .byte 13,"FOUND",$A0
m_ok    = * - $F174
        .byte 13,"O",$CB
        .org $F1E2
msg:    bit msgflg
        bpl msg2
        .org $F1E6
msg1:   lda $F174,y
        php
        and #$7F
        jsr $FFD2
        iny
        plp
        bpl msg1
msg2:   clc
        rts

; ----- Files -----
        .org $F1F5
getin:  lda dfltn
        bne gi1
        lda ndx
        beq gi2
        sei
        jmp getkb
gi1:    jmp chrin
gi2:    clc
        rts
        .org $F20E
chrin:  lda dfltn
        bne ch1
        lda crsw                ; the keyboard: remember where its line starts
        bne ch0
        lda pntr
        sta lxsp+1
        lda tblx
        sta lxsp
ch0:    jmp inscr
ch1:    cmp #3
        bne ch2
        lda crsw                ; the screen
        bne ch0
        lda lnmx
        sta indx
        inc indx
        inc crsw
        bne ch0
ch2:    bcs ch3
        jmp tpin
ch3:    lda status
        beq ch4
        lda #13
        clc
        rts
ch4:    jmp acptrx
        .org $F27A
chrout: pha
        lda dflto
        cmp #3
        bne co5
        pla
        jmp prt
co5:    bcc co6
        pla
        jmp ciout
co6:    pla
        jmp tpout
; A byte from the bus, without touching X.
acptrx: txa
        pha
        jsr acptr
        sta data
        pla
        tax
        lda data
        clc
        rts
; Finds file X, or the one that was in la: Z if it’s there, with X its place in the tables.
lookup: lda #0
        sta status
        txa
lookupa: ldx ldtnd
lk1:    dex
        bmi lk2
        cmp lat,x
        bne lk1
lk2:    rts
getfil: lda lat,x
        sta la
        lda fat,x
        sta fa
        lda sat,x
        sta sa
        rts
        .org $F2C7
chkin:  jsr lookup
        beq ck1
        jmp err3
ck1:    jsr getfil
        lda fa
        beq ck5
        cmp #3
        beq ck5
        bcs ck2
        ldx sa
        cpx #$60
        beq ck5
        jmp err6
ck2:    jsr talk
        lda sa
        bpl ck3
        jsr tkatn
        jmp ck4
ck3:    jsr tksa
ck4:    lda fa
        bit status
        bpl ck5
        jmp err5
ck5:    sta dfltn
        clc
        rts
        .org $F309
chkout: jsr lookup
        beq cq1
        jmp err3
cq1:    jsr getfil
        lda fa
        bne cq2
cq0:    jmp err7
cq2:    cmp #3
        beq cq6
        bcs cq3
        ldx sa
        cpx #$60
        beq cq0
        bne cq6
cq3:    jsr listen
        lda sa
        bpl cq4
        jsr atnoff
        bne cq5
cq4:    jsr second
cq5:    lda fa
        bit status
        bpl cq6
        jmp err5
cq6:    sta dflto
        clc
        rts
        .org $F34A
close:  jsr lookupa
        beq cs1
        clc
        rts
cs1:    jsr getfil
        txa
        pha
        lda fa
        beq cs4
        cmp #3
        beq cs4
        bcs cs3
        jsr tpclose
        jmp cs4
cs3:    jsr clsei
cs4:    pla
        tax
; Takes X out of the tables, by moving the last one there.
remove: dec ldtnd
        ldy ldtnd
        lda lat,y
        sta lat,x
        lda fat,y
        sta fat,x
        lda sat,y
        sta sat,x
        clc
        rts
clsei:  bit sa
        bmi ce1
        lda fa
        jsr listen
        lda sa
        and #$EF
        ora #$E0
        jsr second
        jsr unlsn
ce1:    clc
        rts
        .org $F3CF
        jmp lookup
        .org $F3DF
        jmp getfil
        .org $F3EF
clall:  lda #0
        sta ldtnd
        .org $F3F3
clrchn: ldx #3
        cpx dflto
        bcs cc1
        jsr unlsn
cc1:    ldx #3
        cpx dfltn
        bcs cc2
        jsr untlk
cc2:    jmp devs
        .org $F40A
open:   ldx la
        bne op4
        jmp err6
op4:    jsr lookup
        bne op5
        jmp err2
op5:    ldx ldtnd
        cpx #10
        bcc op6
        jmp err1
op6:    inc ldtnd
        lda la
        sta lat,x
        lda sa
        ora #$60
        sta sa
        sta sat,x
        lda fa
        sta fat,x
        beq op8
        cmp #3
        beq op8
        bcc op7
        jsr openi
        bcs op9
op8:    clc
        rts
op7:    cmp #2
        beq op10
        jsr tpopen
        bcc op8
op9:    pha                     ; it’s not open after all
        jsr op11
        pla
        sec
        rts
op10:   jsr op11
        jmp err5
op11:   ldx ldtnd
        dex
        stx ldtnd
        rts
        .org $F495
; Tells a drive a file’s name.
openi:  lda sa
        bmi oi3
        ldy fnlen
        beq oi3
        lda #0
        sta status
        lda fa
        jsr listen
        lda sa
        ora #$F0
        jsr second
        lda status
        bpl oi1
        jmp err5
oi1:    ldy #0
oi2:    lda (fnadr),y
        jsr ciout
        iny
        cpy fnlen
        bne oi2
        jsr unlsn
        lda status              ; (other drives heard its number, but nobody the name)
        bpl oi3
        jmp err5
oi3:    clc
        rts

; ----- LOAD and SAVE -----
        .org $F542
load:   stx memuss
        sty memuss+1
        jmp ($0330)
        .org $F549
nload:  sta verck
        lda #0
        sta status
        lda fa
        beq ld0
        cmp #3
        beq ld0
        bcs ld1
        jmp tpload
ld0:    jmp err9
ld1:    ldy fnlen
        bne ld2
        jmp err8
ld2:    lda sa
        pha
        jsr search
        lda #$60
        sta sa
        jsr openi
        bcs ld9
        lda fa
        jsr talk
        lda sa
        jsr tksa
        jsr acptr
        sta eal
        lda status
        lsr
        lsr
        bcs ld8
        jsr acptr
        sta eal+1
        pla
        bne ld3
        jsr useours
ld3:    jsr loadmsg
ld4:    lda #$FD
        and status
        sta status
        jsr $FFE1
        beq ld7
        jsr acptr
        tax
        lda status
        lsr
        lsr
        bcs ld4
        txa
        jsr storev
        bit status
        bvc ld4
        jsr untlk
        jsr clsei
ldend:  clc
        ldx eal
        ldy eal+1
        rts
ld7:    jsr clsei
broken: lda #0
        sec
        rts
ld8:    jsr untlk
        jsr clsei
        pla
        jmp err4
ld9:    tax
        pla
        txa
        sec
        rts
useours: lda memuss
        sta eal
        lda memuss+1
        sta eal+1
        rts
; A into memory, or against it.
storev: ldy verck
        beq sv1
        ldy #0
        cmp (eal),y
        beq sv2
        lda #$10
        jsr orst
        bne sv2
sv1:    sta (eal),y
sv2:    inc eal
        bne sv3
        inc eal+1
sv3:    rts
        .org $F647
search: lda msgflg
        bpl se9
        ldy #m_srch
        jsr msg1
        lda fnlen
        beq se9
        ldy #m_for
        jsr msg1
        .org $F659
outfn:  ldy fnlen
        beq se9
        ldy #0
se1:    lda (fnadr),y
        jsr $FFD2
        iny
        cpy fnlen
        bne se1
se9:    rts
        .org $F66A
loadmsg: ldy #m_load
        lda verck
        beq lm1
        ldy #m_vfy
lm1:    jmp msg
        .org $F675
save:   stx eal
        sty eal+1
        tax
        lda 0,x
        sta stal
        lda 1,x
        sta stal+1
        jmp ($0332)
        .org $F685
nsave:  lda fa
        beq sa0
        cmp #3
        beq sa0
        bcs sa1
        jmp tpsave
sa0:    jmp err9
sa1:    ldy fnlen
        bne sa2
        jmp err8
sa2:    lda #$61
        sta sa
        jsr openi
        bcs sa9
        jsr savemsg
        lda fa
        jsr listen
        lda sa
        jsr second
        lda stal
        sta sal
        jsr ciout
        lda stal+1
        sta sal+1
        jsr ciout
sa3:    jsr sadone
        bcs sa5
        ldy #0
        lda (sal),y
        jsr ciout
        jsr $FFE1
        bne sa4
        jsr clsei
        jmp broken
sa4:    inc sal
        bne sa3
        inc sal+1
        bne sa3
sa5:    jsr unlsn
        jsr clsei
        clc
sa9:    rts
sadone: lda sal
        cmp eal
        lda sal+1
        sbc eal+1
        rts
        .org $F728
savemsg: ldy #m_save
        jsr msg
        jmp savemore

; ----- The clock, and STOP -----
        .org $F734
udtim:  inc clock+2
        bne ud1
        inc clock+1
        bne ud1
        inc clock
ud1:    lda clock               ; back to 0 after a day
        cmp #$4F
        bcc ud2
        lda clock+1
        cmp #$1A
        bcc ud2
        lda #0
        sta clock
        sta clock+1
        sta clock+2
ud2:    lda $912F
        sta stopkey
        rts
        .org $F760
rdtim:  sei
        lda clock+2
        ldx clock+1
        ldy clock
        .org $F767
settim: sei
        sta clock+2
        stx clock+1
        sty clock
        cli
        rts
        .org $F770
stop:   lda stopkey
        cmp #$FE
        bne st1
        php
        jsr $FFCC
        sta ndx
        plp
st1:    rts
        .org $F77E
err1:   lda #1                  ; too many files
        .byte $2C
err2:   lda #2                  ; that’s open already
        .byte $2C
err3:   lda #3                  ; and that’s not
        .byte $2C
err4:   lda #4                  ; not found
        .byte $2C
err5:   lda #5                  ; no such device
        .byte $2C
err6:   lda #6                  ; not for input
        .byte $2C
err7:   lda #7                  ; or not for output
        .byte $2C
err8:   lda #8                  ; no name
        .byte $2C
err9:   lda #9                  ; not from there
        pha
        jsr $FFCC
        ldy #m_io
        bit msgflg
        bvc er1
        jsr msg1
        pla
        pha
        ora #$30
        jsr $FFD2
er1:    pla
        sec
        rts

; ----- Tape -----
; A pulse is one wave, of three lengths. A byte’s a long one and a middling one, then two for each bit: short then
; middling for a 0, the other way for a 1; and a ninth bit to make the ones odd. A long and a short end a block.
; Everything’s there twice: the first copy after bytes counting down from $89, the other from $09.

; Finds the next header: carry if there’s none, with what to say about it.
        .org $F7AF
anyhdr: jsr tpbuf
        jsr readbl
        bcs ah9
        bne anyhdr
        ldy #0
        lda (tape1),y
        cmp #5                  ; the end of the tape
        beq ah4
        bcs anyhdr
        cmp #2                  ; part of a file
        beq anyhdr
ah1:    lda msgflg
        bpl ah3
        ldy #m_found
        jsr msg1
        ldy #5
ah2:    lda (tape1),y
        jsr $FFD2
        iny
        cpy #21
        bne ah2
ah3:    clc
        rts
ah4:    lda #4
        sec
ah9:    rts
        .org $F7E7
; Writes a header, of sort A.
header: pha
        ldy #191
        lda #32
hd1:    sta (tape1),y
        dey
        bne hd1
        pla
        sta (tape1),y
        iny
        lda stal
        sta (tape1),y
        iny
        lda stal+1
        sta (tape1),y
        iny
        lda eal
        sta (tape1),y
        iny
        lda eal+1
        sta (tape1),y
        ldy #0
hd2:    cpy fnlen
        beq hd3
        lda (fnadr),y
        sty tmp
        iny
        iny
        iny
        iny
        iny
        sta (tape1),y
        ldy tmp
        iny
        cpy #187
        bne hd2
hd3:    jsr tpbuf
        lda #$6A
        jmp writbl
        .org $F84D
        ldx tape1
        ldy tape1+1
        rts
        .org $F854
        jmp tpbuf
        .org $F867
; The next header with the name that’s wanted.
fndhdr: jsr anyhdr
        bcs fh9
        ldy #0
fh1:    cpy fnlen
        beq fh8
        lda (fnadr),y
        sty tmp
        iny
        iny
        iny
        iny
        iny
        cmp (tape1),y
        bne fndhdr
        ldy tmp
        iny
        bne fh1
fh8:    clc
fh9:    rts
        .org $F894
        jmp play
        .org $F8C0
; From sal up to from: the whole buffer.
tpbuf:  lda tape1
        sta sal
        clc
        adc #192
        sta from
        lda tape1+1
        sta sal+1
        adc #0
        sta from+1
        lda #0
        sta tmp                 ; (it’s to be loaded, whatever verck says)
        rts
; Waits for the tape’s keys.
play:   jsr sense
        beq pl9
        ldy #m_play
pl1:    lda msgflg              ; (they’re said even when a program loads another)
        jsr msg1
pl2:    jsr tpstop
        beq pl8
        jsr sense
        bne pl2
        ldy #m_ok
        jsr msg
pl9:    clc
        rts
pl8:    pla                     ; STOP: back to whoever called this one’s caller
        pla
        jmp broken
record: jsr sense
        beq pl9
        lda #13
        jsr $FFD2
        ldy #m_rec
        bne pl1
sense:  lda $911F
        and #$40
        rts
tpstop: lda $912F
        cmp #$FE
        rts
; The motor, and nothing else to do till it’s off.
begin:  sei
        lda #1
        sta cas1
        lda $911C
        and #$FD
        sta $911C
        lda #$F7                ; (the column with STOP in it)
        sta $9120
        lda #$FF
        sta $9128
        sta $9129
        rts
done:   lda $911C
        ora #2
        sta $911C
        cli
        rts

; How long till the next pulse is over, in fours of cycles; 255 for anything too long.
pulse:  ldy #0
pu1:    lda $912D
        and #2
        bne pu3
        dey
        bne pu1
        jsr tpstop
        bne pu1
        ldx stack               ; STOP
        txs
        jsr done
        jmp broken
pu3:    ldy $9129
        lda $9128
        cpy $9129
        bne pu3
        bit $9121
        tax                     ; the timer counts down, so it’s the last less this
        sec
        eor #$FF
        adc last
        sta tape_a
        tya
        eor #$FF
        adc last+1
        stx last
        sty last+1
        cmp #4
        bcs pu5
        lsr
        ror tape_a
        lsr
        ror tape_a
        lda tape_a
        rts
pu5:    lda #255
        rts
stack   = $B0

; 0 for a short one, 1 middling, 2 long.
class:  jsr pulse
        cmp th1
        bcs cl5
        lda #0
        rts
cl5:    cmp th2
        lda #1
        bcc cl6
        lda #2
cl6:    rts

; A byte, or carry for the end of the block.
rdbyte: jsr class
        cmp #2
        beq rb1
        lda #1
        sta errs
        bne rdbyte
rb1:    jsr class
        cmp #1
        bcc rb9
        lda #9
        sta bits
        lda #1
        sta prty
rb2:    ror byte
        jsr class
        sta span
        jsr class
        cmp span
        bne rb3
        lda #1                  ; two alike: that’s no bit
        sta errs
rb3:    bcs rb4                 ; (carry for a 0)
        inc prty
        sec
        bcs rb5
rb4:    clc
rb5:    dec bits
        bne rb2
        lda prty
        lsr
        bcc rb6
        lda #1
        sta errs
rb6:    lda byte
        clc
        rts
rb9:    sec
        rts

; Finds the start of a block: a long run of pulses all the same, that end with a long one. Then it’s counted in, from
; $89 or from $09, which is left in A.
findbl: ldx #0
        stx copy
fb1:    jsr pulse
        cmp #255
        beq findbl
        sec
        sbc span
        bcs fb2
        eor #$FF
        adc #1
fb2:    cmp #20
        bcs fb3
        lda tape_a
        clc
        adc span
        ror
        sta span
        inc copy
        bpl fb1
        dec copy
        bne fb1
fb3:    lda copy
        cmp #40
        lda tape_a
        bcs fb4
fb3b:   sta span
        jmp findbl
fb4:    lda span                ; short’s this long, so middling’s from 1 3/16 times it, and long from 1 9/16
        lsr
        lsr
        lsr
        lsr
        sta th1
        asl
        adc th1
        adc span
        sta th1
        lda span
        lsr
        sta th2
        lsr
        lsr
        lsr
        adc th2
        adc span
        sta th2
        lda tape_a
        cmp th2
        bcs fb4b
        cmp th1                 ; (a short one that’s come a bit late is still one)
        bcc fb1
        bcs fb3b
fb4b:
        jsr rb1
        bcs findbl
        sta copy
        and #$7F
        cmp #9
        bne findbl
fb5:    dec copy
        lda copy
        and #$7F
        beq fb6
        jsr rdbyte
        bcs findbl
        cmp copy
        bne findbl
        beq fb5
fb6:    lda copy                ; ($80, or 0)
        sta copy
        lda #0
        sta errs
        sta sum
        rts

; Reads a block to sal, up to from: the first copy, and the second if that’s spoilt. Not zero says both were. tmp says whether it’s to be compared.
readbl: tsx
        stx stack
        jsr begin
re1:    jsr findbl
        lda good
        ldx #0
        stx good
        bit copy                ; (a second copy will do, if its first wasn’t heard)
        bmi re2
        cmp #0
        bne re1
re2:    lda sal
        pha
        lda sal+1
        pha
re3:    jsr rdbyte
        bcs re8
        pha
        eor sum
        sta sum
        pla
        ldy #0
        ldx tmp
        bne re4
        sta (sal),y
re4:    cmp (sal),y
        beq re5
        lda #$10
        jsr orst
re5:    inc sal
        bne re6
        inc sal+1
re6:    lda sal
        cmp from
        lda sal+1
        sbc from+1
        bcc re3
        jsr rdbyte
        bcs re8
        eor sum
        ora errs
        bne re8
        pla
        pla
        lda copy
        sta good
        jsr done
        lda #0
        clc
        rts
re8:    pla
        sta sal+1
        pla
        sta sal
        bit copy
        bmi re1                 ; there’s another
        jsr done                ; and that was it
        lda #1
        clc
        rts

; Writes sal to from, with A’s 256s of pulses before it.
writbl: pha
        jsr begin
        ldx #0
wb0:    dey                     ; (up to speed)
        bne wb0
        dex
        bne wb0
        pla
        sta bits
        lda sal
        sta last
        lda sal+1
        sta last+1
        lda #$80
        sta copy
        lda #0
        jsr leader
wb1:    lda #9
        sta bits
wb2:    lda bits
        ora copy
        jsr write
        dec bits
        bne wb2
        lda last
        sta sal
        lda last+1
        sta sal+1
        lda #0
        sta sum
wb3:    ldy #0
        lda (sal),y
        jsr write
        inc sal
        bne wb4
        inc sal+1
wb4:    lda sal
        cmp from
        lda sal+1
        sbc from+1
        bcc wb3
        lda sum
        jsr write
        lda #long
        jsr wave
        lda #1
        sta bits
        lda #80
        jsr leader
        asl copy
        bcs wb1
        jsr done
        clc
        rts
short   = 31                    ; how many times round, for half of each
medium  = 46
long    = 62
write:  sta byte
        eor sum
        sta sum
        lda #long
        jsr wave
        lda #medium
        jsr wave
        lda #8
        sta inbyte
        lda #1
        sta prty
wr1:    lsr byte
        bcc wr2
        inc prty
wr2:    jsr wbit
        dec inbyte
        bne wr1
        lsr prty
wbit:   lda #short
        bcc wr3
        lda #medium
wr3:    pha
        jsr wave
        pla
        eor #short ^ medium
wave:   ldy #2
wv1:    pha
        lda $9120
        eor #8
        sta $9120
        pla
        tax
wv2:    dex
        bne wv2
        dey
        bne wv1
        rts
leader: sta inbyte
le1:    lda #short
        jsr wave
        dec inbyte
        bne le1
        dec bits
        bne le1
        rts

; LOAD from tape.
tpload: jsr play
        jsr search
tl1:    lda fnlen
        beq tl2
        jsr fndhdr
        jmp tl3
tl2:    jsr anyhdr
tl3:    bcs tl9
        ldy #0
        lda (tape1),y
        cmp #4                  ; (a file, not a program)
        beq tl1
        ldy #1
        cmp #3
        beq tl4
        lda sa
        bne tl4
        lda memuss
        ldx memuss+1
        jmp tl5
tl4:    lda (tape1),y
        pha
        iny
        lda (tape1),y
        tax
        pla
tl5:    sta sal
        stx sal+1
        sec                     ; where it ends is where it starts, and as long as it was
        ldy #3
        lda (tape1),y
        ldy #1
        sbc (tape1),y
        sta from
        ldy #4
        lda (tape1),y
        ldy #2
        sbc (tape1),y
        sta from+1
        clc
        lda from
        adc sal
        sta from
        sta eal
        lda from+1
        adc sal+1
        sta from+1
        sta eal+1
        jsr loadmsg
        lda verck
        sta tmp
        jsr readfb
        bcs tl8
        jmp ldend
tl8:    rts
tl9:    cmp #4
        beq tl10
        rts
tl10:   jmp err4

; SAVE to it.
tpsave: jsr record
        jsr savemsg
        lda sa
        and #1
        asl
        ora #1
        jsr header
        lda stal
        sta sal
        lda stal+1
        sta sal+1
        lda eal
        sta from
        lda eal+1
        sta from+1
        lda #$1A
        jsr writbl
        lda sa
        and #2
        beq ts9
        lda #5
        jsr header
ts9:    clc
        rts
savemore: bit msgflg
        bpl ts8
        jmp outfn
ts8:    rts

; ----- From the start -----
        .org $FD22
reset:  ldx #$FF
        sei
        txs
        cld
        jsr isrom
        bne rs1
        jmp ($A000)
rs1:    jsr ramtas
        jsr restor
        jsr ioinit
        jsr cint1
        cli
        jmp ($C000)
        .org $FD3F
isrom:  ldx #5
ir6:    lda mark-1,x
        cmp $A003,x
        bne ir7
        dex
        bne ir6
ir7:    rts
        .org $FD4D
mark:   .byte $41,$30,$C3,$C2,$CD
        .org $FD52
restor: ldx #<vectab
        ldy #>vectab
        clc
        .org $FD57
vector: stx memuss
        sty memuss+1
        ldy #31
ve1:    lda vectors,y
        bcs ve2
        lda (memuss),y
ve2:    sta (memuss),y
        sta vectors,y
        dey
        bpl ve1
        rts
        .org $FD6D
vectab: .word irq,break,nmi,open,close,chkin,chkout,clrchn
        .word chrin,chrout,stop,getin,clall,break,nload,nsave
        .org $FD8D
ramtas: lda #0
        tax
rm1:    sta 0,x
        sta $0200,x
        sta $0300,x
        inx
        bne rm1
        ldx #<$033C
        ldy #>$033C
        stx tape1
        sty tape1+1
        ldy #$04                ; what BASIC gets: with 8K or more it’s all in one piece,
        sty sal+1
        jsr isram
        lda #$04
        bcc rm2
        lda #$10
rm2:    sta memstr+1
        lda #$1E
        sta hibase
        ldy #$20
        sty sal+1
        jsr isram
        bcs rm5
        ldy #$12                ; and the screen’s moved to be under it
        sty memstr+1
        ldy #$10
        sty hibase
rm4:    inc sal+1
        bmi rm5
        jsr isram
        bcc rm4
rm5:    lda sal+1
        cmp #$20
        bne rm6
        lda #$1E
rm6:    sta memsiz+1
        rts
; What the tape’s interrupts would be, if it used any.
        .org $FDF1
        .word irq,irq,irq,irq
        .org $FDF9
ioinit: lda #$7F
        sta $911E
        sta $912E
        lda #$40
        sta $911B
        sta $912B
        lda #$FE                ; the motor’s off
        sta $911C
        lda #$DC                ; and nothing’s holding the serial bus
        sta $912C
        ldx #0
        stx $9112
        stx $9123
        stx $911F
        dex
        stx $9122
        lda #$80
        sta $9113
        lda #$82
        sta $911E
        lda #$C0
        sta $912E
        lda #0
        sta $911F
        jmp timing

        .org $FE49
setnam: sta fnlen
        stx fnadr
        sty fnadr+1
        rts
        .org $FE50
setlfs: sta la
        stx fa
        sty sa
        rts
        .org $FE57
readst: lda status
        rts
        .org $FE66
setmsg: sta msgflg
        lda status
orst:   ora status
        sta status
        rts
        .org $FE6F
settmo: sta timout
        rts
        .org $FE73
memtop: bcc mt1
        ldx memsiz
        ldy memsiz+1
mt1:    stx memsiz
        sty memsiz+1
        rts
        .org $FE82
membot: bcc mb1
        ldx memstr
        ldy memstr+1
mb1:    stx memstr
        sty memstr+1
        rts

        .org $FEA9
nmient: sei
        jmp ($0318)
        .org $FEAD
nmi:    pha
        txa
        pha
        tya
        pha
        lda $911D
        bpl nm9
        jsr isrom
        bne nm1
        jmp ($A002)
nm1:    bit $9111
        jsr udtim
        jsr $FFE1
        bne nm9
        jmp break
        .org $FED2
break:  jsr restor
        jsr ioinit
        jsr cint1
        jmp ($C002)
nm9:    jmp back1
; A sixtieth of a second, on either machine.
timing: jsr ispal
        lda #<18471
        ldx #>18471
        bcs tm1
        lda #<17043
        ldx #>17043
tm1:    sta $9126
        stx $9125
        rts

        .org $FF56
back1:  pla
        tay
        pla
        tax
        pla
        rti
        .org $FF72
irqent: pha
        txa
        pha
        tya
        pha
        tsx
        lda $0104,x
        and #$10
        beq ie1
        jmp ($0316)
ie1:    jmp ($0314)

; ----- The calls -----
        .org $FF8A
        jmp restor
        jmp vector
        jmp setmsg
        jmp second
        jmp tksa
        jmp memtop
        jmp membot
        jmp scnkey
        jmp settmo
        jmp acptr
        jmp ciout
        jmp untlk
        jmp unlsn
        jmp listen
        jmp talk
        jmp readst
        jmp setlfs
        jmp setnam
        jmp ($031A)
        jmp ($031C)
        jmp ($031E)
        jmp ($0320)
        jmp ($0322)
        jmp ($0324)
        jmp ($0326)
        jmp load
        jmp save
        jmp settim
        jmp rdtim
        jmp ($0328)
        jmp ($032A)
        jmp ($032C)
        jmp udtim
        jmp screen
        jmp plot
        jmp iobase
        .org $FFFA
        .word nmient,reset,irqent
