; BASIC for MacVic: a whole VIC-20 BASIC V2 that’s free to share.
;
; It’s Microsoft’s own BASIC for the 6502, version 1.1, from the source they published in 2025 under the MIT
; licence (https://github.com/microsoft/BASIC-M6502, commit 7460af2c), with its COMMODORE switches set. For
; MacVic it was turned from MACRO-10 into this assembler’s language, and fitted to the VIC-20: its page zero,
; the KERNAL’s calls for files and for errors, the vectors at $0300, STOP, SYS with registers, and the places
; in the ROM that programs are known to call. Comments in capitals are Microsoft’s.
;
; The VIC-20’s own ROM was never looked at. It does the same things, so programs keep the same tokens and the
; same addresses in page zero, but not every byte is in the same place.
;
; Copyright (c) Microsoft Corporation. MIT licence: see Licences/Microsoft BASIC.txt.
; Changes copyright (c) 2026 the MacVic authors, under the same licence.

numlev  = 23                    ;NUMBER OF STACK LEVELS RESERVED BY AN EXPLICIT CALL TO "GETSTK".
strsiz  = 3                     ;# OF LOCS PER STRING DESCRIPTOR.
numtmp  = 3                     ;NUMBER OF STRING TEMPORARIES.
addprc  = 1                     ;FOR ADDITIONAL PRECISION.
clmwid  = 10
pi      = 255                   ;VALUE OF PI CHARACTER FOR COMMODORE.
stkend  = $1FB
buf     = $0200
buflen  = 89

; The KERNAL.
iobase  = $FFF3
plot    = $FFF0
clall   = $FFE7
getin   = $FFE4
stopkey = $FFE1
saveit2 = $FFD8
loadit  = $FFD5
chrout  = $FFD2
chrin   = $FFCF
clrchn  = $FFCC
chkout  = $FFC9
chkin   = $FFC6
close   = $FFC3
open    = $FFC0
setnam  = $FFBD
setlfs  = $FFBA
readst  = $FFB7
settim  = $FFDB
rdtim   = $FFDE
membot  = $FF9C
memtop  = $FF99
setmsg  = $FF90
cqstat  = $90

; Page zero, where every VIC-20 has it.
adray1  = $03                   ;the address of AYINT, and of GIVAYF, for programs to use
adray2  = $05
charac  = $07                   ;A DELIMITING CHARACTER.
integr  = charac                ;A ONE-BYTE INTEGER FROM "QINT".
endchr  = $08                   ;THE OTHER DELIMITING CHARACTER.
trmpos  = $09                   ;where TAB found the cursor
verck   = $0A                   ;0 for LOAD, 1 for VERIFY
count   = $0B                   ;A GENERAL COUNTER.
dimflg  = $0C                   ;whether DIM’s looking for a variable
valtyp  = $0D                   ;0=NUMERIC $FF=STRING.
intflg  = $0E                   ;TELLS IF INTEGER.
dores   = $0F                   ;WHETHER CAN OR CAN'T CRUNCH RES'D WORDS.
garbfl  = dores                 ;WHETHER TO DO GARBAGE COLLECTION.
subflg  = $10                   ;FLAG WHETHER SUB'D VARIABLE ALLOWED.
inpflg  = $11                   ;FLAGS WHETHER WE ARE DOING "INPUT" OR "READ".
tansgn  = $12                   ;USED IN DETERMINING SIGN OF TANGENT.
domask  = tansgn                ;MASK IN USE BY RELATION OPERATIONS.
channl  = $13                   ;HOLDS CHANNEL NUMBER.
linnum  = $14                   ;LOCATION TO STORE LINE NUMBER
poker   = linnum                ;SET UP LOCATION USED BY POKE.
temppt  = $16                   ;POINTER AT FIRST FREE TEMP DESCRIPTOR.
lastpt  = $17                   ;POINTER TO LAST-USED STRING TEMPORARY.
tempst  = $19                   ;STORAGE FOR NUMTMP TEMP DESCRIPTORS.
index1  = $22                   ;INDEXES.
index   = index1
index2  = $24
resho   = $26                   ;RESULT OF MULTIPLIER AND DIVIDER.
resmoh  = $27
resmo   = $28
reslo   = $29
addend  = resmo                 ;TEMPORARY USED BY "UMULT".
txttab  = $2B                   ;POINTER TO BEGINNING OF TEXT.
vartab  = $2D                   ;POINTER TO START OF SIMPLE VARIABLE SPACE.
arytab  = $2F                   ;POINTER TO BEGINNING OF ARRAY TABLE.
strend  = $31                   ;END OF STORAGE IN USE.
fretop  = $33                   ;TOP OF STRING FREE SPACE.
frespc  = $35                   ;POINTER TO NEW STRING.
memsiz  = $37                   ;HIGHEST LOCATION IN MEMORY.
curlin  = $39                   ;CURRENT LINE #. SET TO 0,255 FOR DIRECT STATEMENTS.
oldlin  = $3B                   ;OLD LINE NUMBER
oldtxt  = $3D                   ;OLD TEXT POINTER. POINTS AT STATEMENT TO BE EXEC'D NEXT.
datlin  = $3F                   ;DATA LINE # -- REMEMBER FOR ERRORS.
datptr  = $41                   ;POINTER TO DATA.
inpptr  = $43                   ;THIS REMEMBERS WHERE INPUT IS COMING FROM.
varnam  = $45                   ;VARIABLE'S NAME IS STORED HERE.
varpnt  = $47                   ;POINTER TO VARIABLE IN MEMORY.
fdecpt  = varpnt                ;POINTER INTO POWER OF TENS OF "FOUT".
forpnt  = $49                   ;A VARIABLE'S POINTER FOR "FOR" LOOPS AND "LET" STATEMENTS.
lstpnt  = forpnt                ;PNTR TO LIST STRING.
andmsk  = forpnt                ;THE MASK USED BY WAIT FOR ANDING.
eormsk  = forpnt+1              ;THE MASK FOR EORING IN WAIT.
opptr   = $4B                   ;POINTER TO CURRENT OP'S ENTRY IN "OPTAB".
vartxt  = opptr                 ;POINTER INTO LIST OF VARIABLES.
opmask  = $4D                   ;MASK CREATED BY CURRENT OPERATOR.
defpnt  = $4E                   ;POINTER USED IN FUNCTION DEFINITION.
grbpnt  = defpnt                ;ANOTHER USED IN GARBAGE COLLECTION.
tempf3  = defpnt                ;A THIRD FAC TEMPORARY (4 BYTES).
dscpnt  = $50                   ;POINTER TO A STRING DESCRIPTOR.
four6   = $53                   ;VARIABLE CONSTANT USED BY GARB COLLECT.
jmper   = $54
size    = jmper+1
oldov   = jmper+2               ;THE OLD OVERFLOW.
tempf1  = $57
highds  = $58                   ;DESINATION OF HIGHEST ELEMENT IN BLT.
hightr  = $5A                   ;SOURCE OF HIGHEST ELEMENT TO MOVE.
tempf2  = $5C
lowds   = $5D                   ;LOCATION OF LAST BYTE TRANSFERRED INTO.
lowtr   = $5F                   ;LAST THING TO MOVE IN BLT.
arypnt  = highds                ;A POINTER USED IN ARRAY BUILDING.
grbtop  = lowtr                 ;A POINTER USED IN GARBAGE COLLECTION.
deccnt  = lowds                 ;NUMBER OF PLACES BEFORE DECIMAL POINT.
tenexp  = lowds+1               ;HAS A DPT BEEN INPUT?
dptflg  = lowtr                 ;BASE TEN EXPONENT.
expsgn  = lowtr+1               ;SIGN OF BASE TEN EXPONENT.
fac     = $61                   ;THE FLOATING ACCUMULATOR
facexp  = $61
facho   = $62                   ;MOST SIGNIFICANT BYTE OF MANTISSA.
facmoh  = $63
facmo   = $64                   ;MIDDLE ORDER OF MANTISSA.
faclo   = $65                   ;LEAST SIG BYTE OF MANTISSA.
facsgn  = $66                   ;SIGN OF FAC (0 OR -1) WHEN UNPACKED.
sgnflg  = $67                   ;SIGN OF FAC IS PRESERVED BERE BY "FIN".
degree  = sgnflg                ;A COUNT USED BY POLYNOMIALS.
dsctmp  = fac                   ;THIS IS WHERE TEMP DESCS ARE BUILT.
indice  = facmo                 ;INDICE IS SET UP HERE BY "QINT".
bits    = $68                   ;SOMETHING FOR "SHIFTR" TO USE.
argexp  = $69                   ;THE FLOATING ARGUMENT (UNPACKED)
argho   = $6A
argmoh  = $6B
argmo   = $6C
arglo   = $6D
argsgn  = $6E
arisgn  = $6F                   ;A SIGN REFLECTING THE RESULT.
facov   = $70                   ;OVERFLOW BYTE OF THE FAC.
strng1  = arisgn                ;POINTER TO A STRING OR DESCRIPTOR.
fbufpt  = $71                   ;POINTER INTO FBUFFR USED BY FOUT.
bufptr  = fbufpt                ;POINTER TO BUF USED BY "CRUNCH".
strng2  = fbufpt                ;POINTER TO STRING OR DESC.
polypt  = fbufpt                ;POINTER INTO POLYNOMIAL COEFFICIENTS.
curtol  = fbufpt                ;ABSOLUTE LINEAR INDEX IS FORMED HERE.
; "CHRGET" USING [TXTPTR] AS THE CURRENT TEXT PNTR FETCHES A NEW CHARACTER INTO ACCA AFTER INCREMENTING
; [TXTPTR] AND SETS CONDITION CODES ACCORDING TO WHAT'S IN ACCA.
;	NOT C=	NUMERIC	  ("0" THRU "9")
;	Z=	":" OR END-OF-LINE (A NULL)
; It’s in ROM at INITAT, and copied here to run.
chrget  = $73
chrgot  = $79
txtptr  = $7A
qnum    = $80
rndx    = $8B
lofbuf  = $FF                   ;THE LOW FAC BUFFER. COPYABLE.
fbuffr  = $0100                 ;BUFFER FOR "FOUT". ON PAGE 1 SO THAT STRING IS NOT COPIED.

; The vectors.
ierror  = $0300
imain   = $0302
icrnch  = $0304
iqplop  = $0306
igone   = $0308
ieval   = $030A
sareg   = $030C                 ;what SYS gives the registers, and gets back
usrpok  = $00                   ;a JMP, and where USR goes

; ----- Dispatch tables, reserved words, and error texts -----
        .org $C000
        .word init
        .word warm
        .raw "macvicbas"         ;(a program could look, though none should)
stmdsp: .word end-1
        .word for-1
        .word next-1
        .word data-1
        .word inputn-1
        .word input-1
        .word dim-1
        .word read-1
        .word let-1
        .word goto-1
        .word run-1
        .word if-1
        .word restor-1
        .word gosub-1
        .word return-1
        .word rem-1
        .word stop-1
        .word ongoto-1
        .word fnwait-1
        .word loadt-1
        .word savet-1
        .word verfyt-1
                                ;ADDRESS OF SAVE
        .word def-1
        .word poke-1
        .word printn-1
        .word print-1
        .word cont-1
        .word list-1
        .word clear-1
        .word cmd-1
        .word sys-1
        .word opent-1
        .word closet-1
        .word get-1
                                ;FILL W/ GET ADDR.
        .word scrath-1
fundsp: .word sgn
        .word int
        .word abs
                                ;INITIALLY NO USER ROUTINE.
usrloc: .word usrpok
        .word fre
        .word pos
        .word sqr
        .word rnd
        .word log
        .word exp
cosfix: .word cos
sinfix: .word sin
tanfix: .word tan
atnfix: .word atn
        .word peek
        .word len
        .word str
        .word val
        .word asc
        .word chr
        .word left
        .word right
        .word mid
optab:  .byte 121
        .word faddt-1
        .byte 121
        .word fsubt-1
        .byte 123
        .word fmultt-1
        .byte 123
        .word fdivt-1
        .byte 127
        .word fpwrt-1
        .byte 80
        .word andop-1
        .byte 70
        .word orop-1
negtab: .byte 125
        .word negop-1
nottab: .byte 90
        .word notop-1
ptdorl: .byte 100               ;PRECEDENCE.
        .word dorel-1           ;OPERATOR ADDRESS.
;
; TOKENS FOR RESERVED WORDS ALWAYS HAVE THE MOST
; SIGNIFICANT BIT ON.
; THE LIST OF RESERVED WORDS:
;
reslst: .shift "END"
endtk   = $80
        .shift "FOR"
fortk   = $81
        .shift "NEXT"
        .shift "DATA"
datatk  = $83
        .shift "INPUT#"
        .shift "INPUT"
        .shift "DIM"
        .shift "READ"
        .shift "LET"
        .shift "GOTO"
gototk  = $89
        .shift "RUN"
        .shift "IF"
        .shift "RESTORE"
        .shift "GOSUB"
gosutk  = $8D
        .shift "RETURN"
        .shift "REM"
remtk   = $8F
        .shift "STOP"
        .shift "ON"
        .shift "WAIT"
        .shift "LOAD"
        .shift "SAVE"
        .shift "VERIFY"
        .shift "DEF"
        .shift "POKE"
        .shift "PRINT#"
        .shift "PRINT"
printk  = $99
        .shift "CONT"
        .shift "LIST"
        .shift "CLR"
        .shift "CMD"
        .shift "SYS"
        .shift "OPEN"
        .shift "CLOSE"
        .shift "GET"
        .shift "NEW"
scratk  = $A2
; END OF COMMAND LIST.
        .byte 'T'
        .byte 'A'
        .byte 'B'
        .byte '('+128
tabtk   = $A3
        .shift "TO"
totk    = $A4
        .shift "FN"
fntk    = $A5
        .byte 'S'
        .byte 'P'
        .byte 'C'
        .byte '('+128           ;MACRO DOESNT LIKE ('S IN ARGUMENTS.
spctk   = $A6
        .shift "THEN"
thentk  = $A7
        .shift "NOT"
nottk   = $A8
        .shift "STEP"
steptk  = $A9
        .shift "+"
plustk  = $AA
        .shift "-"
minutk  = $AB
        .shift "*"
        .shift "/"
        .shift "^"
        .shift "AND"
        .shift "OR"
        .byte 190               ;A GREATER THAN SIGN
greatk  = $B1
        .shift "="
equltk  = $B2
        .byte 188
lesstk  = $B3
;
; NOTE DANGER OF ONE RESERVED WORD BEING A PART
; OF ANOTHER:
; IE . . IF 2 GREATER THAN F OR T=5 THEN...
; WILL NOT WORK!!! SINCE "FOR" WILL BE CRUNCHED!!
; IN ANY CASE MAKE SURE THE SMALLER WORD APPEARS
; SECOND IN THE RESERVED WORD TABLE ("INP" AND "INPUT")
; ANOTHER EXAMPLE: IF T OR Q THEN ... "TO" IS CRUNCHED
;
        .shift "SGN"
onefun  = $B4
        .shift "INT"
        .shift "ABS"
        .shift "USR"
        .shift "FRE"
        .shift "POS"
        .shift "SQR"
        .shift "RND"
        .shift "LOG"
        .shift "EXP"
        .shift "COS"
        .shift "SIN"
        .shift "TAN"
        .shift "ATN"
        .shift "PEEK"
        .shift "LEN"
        .shift "STR$"
        .shift "VAL"
        .shift "ASC"
        .shift "CHR$"
lasnum  = $C7                   ;NUMBER OF LAST FUNCTION
                                ;THAT TAKES ONE ARG
        .shift "LEFT$"
        .shift "RIGHT$"
        .shift "MID$"
        .shift "GO"
gotk    = $CB
        .byte 0                 ;MARKS END OF RESERVED WORD LIST
                                ;UNDEFINED FUNCTION.
; The messages, and a table of where each is: a program can ask for one with LDX #number, JMP ERROR.
errors  .shift "TOO MANY FILES"
em2     .shift "FILE OPEN"
em3     .shift "FILE NOT OPEN"
em4     .shift "FILE NOT FOUND"
em5     .shift "DEVICE NOT PRESENT"
em6     .shift "NOT INPUT FILE"
em7     .shift "NOT OUTPUT FILE"
em8     .shift "MISSING FILE NAME"
em9     .shift "ILLEGAL DEVICE NUMBER"
em10    .shift "NEXT WITHOUT FOR"
em11    .shift "SYNTAX"
em12    .shift "RETURN WITHOUT GOSUB"
em13    .shift "OUT OF DATA"
em14    .shift "ILLEGAL QUANTITY"
em15    .shift "OVERFLOW"
em16    .shift "OUT OF MEMORY"
em17    .shift "UNDEF'D STATEMENT"
em18    .shift "BAD SUBSCRIPT"
em19    .shift "REDIM'D ARRAY"
em20    .shift "DIVISION BY ZERO"
em21    .shift "ILLEGAL DIRECT"
em22    .shift "TYPE MISMATCH"
em23    .shift "STRING TOO LONG"
em24    .shift "FILE DATA"
em25    .shift "FORMULA TOO COMPLEX"
em26    .shift "CAN'T CONTINUE"
em27    .shift "UNDEF'D FUNCTION"
em28    .shift "VERIFY"
em29    .shift "LOAD"
errptr  .word errors,em2,em3,em4,em5,em6,em7,em8,em9,em10,em11,em12,em13,em14,em15,em16,em17,em18
        .word em19,em20,em21,em22,em23,em24,em25,em26,em27,em28,em29,brktxt+2
errnf   = 10
errsn   = 11
errrg   = 12
errod   = 13
errfc   = 14
errov   = 15
errom   = 16
errus   = 17
errbs   = 18
errdd   = 19
errdv0  = 20
errid   = 21
errtm   = 22
errls   = 23
errbd   = 24
errst   = 25
errcn   = 26
erruf   = 27
errvfy  = 28
errlod  = 29
errbrk  = 30
okmsg   .byte 13,"OK",13,0
err:    .byte "  ERROR",0
intxt:  .byte " IN ",0
reddy:  .byte 13,10,"READY.",13,10,0
brktxt: .byte 13,10,"BREAK",0,$A0  ;(both a line and, from the B to the $A0, an error)
; ----- General storage management routines -----
;
; FIND A "FOR" ENTRY ON THE STACK VIA "VARPNT".
;
forsiz  = 2*addprc+16
fndfor: tsx                     ;LOAD XREG WITH STK PNTR.
        inx
        inx
        inx
        inx
                                ;IGNORE ADR(NEWSTT) AND RTS ADDR.
ffloop: lda 257,x               ;GET STACK ENTRY.
        cmp #fortk              ;IS IT A "FOR" TOKEN?
        bne ffrts               ;NO, NO "FOR" LOOPS WITH THIS PNTR.
        lda forpnt+1            ;GET HIGH.
        bne cmpfor
        lda 258,x               ;PNTR IS ZERO, SO ASSUME THIS ONE.
        sta forpnt
        lda 259,x
        sta forpnt+1
cmpfor: cmp 259,x
        bne addfrs              ;NOT THIS ONE.
        lda forpnt              ;GET DOWN.
        cmp 258,x
        beq ffrts               ;WE GOT IT! WE GOT IT!
addfrs: txa
        clc                     ;ADD 16 TO X.
        adc #forsiz
        tax                     ;RESULT BACK INTO X.
        bne ffloop
ffrts:  rts                     ;RETURN TO CALLER.
;
; THIS IS THE BLOCK TRANSFER ROUTINE.
; IT MAKES SPACE BY SHOVING EVERYTHING FORWARD.
;
; ON ENTRY:
; [Y,A]=[HIGHDS]    (FOR REASON).
; [HIGHDS]= DESTINATION OF [HIGH ADDRESS].
; [LOWTR]= LOWEST ADDR TO BE TRANSFERRED.
; [HIGHTR]= HIGHEST ADDR TO BE TRANSFERRED.
;
; A CHECK IS MADE TO ASCERTAIN THAT A REASONABLE
; AMOUNT OF SPACE REMAINS BETWEEN THE BOTTOM
; OF THE STRINGS AND THE HIGHEST LOCATION TRANSFERRED INTO.
;
; ON EXIT:
; [LOWTR] ARE UNCHANGED.
; [HIGHTR]=[LOWTR]-200 OCTAL.
; [HIGHDS]=LOWEST ADDR TRANSFERRED INTO MINUS 200 OCTAL.
;
bltu:   jsr reason              ;ASCERTAIN THAT STRING SPACE WON'T
                                ;BE OVERRUN.
        sta strend
        sty strend+1
bltuc:  sec                     ;PREPARE TO SUBTRACT.
        lda hightr
        sbc lowtr               ;COMPUTE NUMBER OF THINGS TO MOVE.
        sta index               ;SAVE FOR LATER.
        tay
        lda hightr+1
        sbc lowtr+1
        tax                     ;PUT IT IN A COUNTER REGISTER.
        inx                     ;SO THAT COUNTER ALGORITHM WORKS.
        tya                     ;SEE IF LOW PART OF COUNT IS ZERO.
        beq decblt              ;YES, GO START MOVING BLOCKS.
        lda hightr              ;NO, MUST MODIFY BASE ADDR.
        sec
        sbc index               ;BORROW IS OFF SINCE [HIGHTR].GT.[LOWTR].
        sta hightr              ;SAVE MODIFIED BASE ADDR.
        bcs blt1                ;IF NO BORROW, GO SHOVE IT.
        dec hightr+1            ;BORROW IMPLIES SUB 1 FROM HIGH ORDER.
        sec
blt1:   lda highds              ;MOD BASE OF DEST ADDR.
        sbc index
        sta highds
        bcs moren1              ;NO BORROW.
        dec highds+1            ;DECREMENT HIGH ORDER BYTE.
        bcc moren1              ;ALWAYS SKIP.
bltlp:  lda (hightr),y          ;FETCH BYTE TO MOVE
        sta (highds),y          ;MOVE IT IN, MOVE IT OUT.
moren1: dey
        bne bltlp
        lda (hightr),y          ;MOVE LAST OF THE BLOCK.
        sta (highds),y
decblt: dec hightr+1
        dec highds+1            ;START ON NEW BLOCKS.
        dex
        bne moren1
        rts                     ;RETURN TO CALLER.
;
; THIS ROUTINE IS USED TO ASCERTAIN THAT A GIVEN
; NUMBER OF LOCS REMAIN AVAILABLE FOR THE STACK.
;    THE CALL IS:
;	LDAI	NUMBER OF 2-BYTE ENTRIES NEEDED.
;	JSR	GETSTK
;
; THIS ROUTINE MUST BE CALLED BY ANY ROUTINE WHICH PUTS
; AN ARBITRARY AMOUNT OF STUFF ON THE STACK,
; I.E., ANY RECURSIVE ROUTINE LIKE "FRMEVL".
; IT IS ALSO CALLED BY ROUTINES SUCH AS "GOSUB" AND "FOR"
; WHICH MAKE PERMANENT ENTRIES ON THE STACK.
;
; ROUTINES WHICH MERELY USE AND FREE UP THE GUARANTEED
; NUMLEV LOCATIONS NEED NOT CALL THIS.
;
; ON EXIT:
;    [A] AND [X] HAVE BEEN MODIFIED.
;
getstk: asl a                   ;MULT [A] BY 2. NB, CLEARS C BIT.
        adc #2*numlev+(3*addprc)+13;MAKE SURE 2*NUMLEV+13 LOCS
                                ;(13 BECAUSE OF FBUFFR)
        bcs omerr               ;WILL REMAIN IN STACK.
        sta index
        tsx                     ;GET STACKED.
        cpx index               ;COMPARE.
        bcc omerr               ;IF STACK.LE.INDEX1, OM.
        rts
;
; [Y,A] IS A CERTAIN ADDRESS. "REASON" MAKES SURE
; IT IS LESS THAN [FRETOP].
;
reason: cpy fretop+1
        bcc rearts
        bne trymor              ;GO GARB COLLECT.
        cmp fretop
        bcc rearts
trymor: pha
        ldx #8+addprc           ;IF TEMPF2 HAS ZERO IN BETWEEN.
        tya
reasav: pha
        lda highds-1,x          ;SAVE HIGHDS ON STACK.
        dex
        bpl reasav              ;PUT 8 OF THEM ON STK.
        jsr garba2              ;GO GARB COLLECT.
        ldx #256-8-addprc
reasto: pla
        sta highds+8+addprc,x   ;RESTORE AFTER GARB COLLECT.
        inx
        bmi reasto
        pla
        tay
        pla                     ;RESTORE A AND Y.
        cpy fretop+1            ;COMPARE HIGHS
        bcc rearts
        bne omerr               ;HIGHER IS BAD.
        cmp fretop              ;AND THE LOWS.
        bcs omerr
rearts: rts
; ----- Error handler, ready, terminal input, compactify, new, reinit -----
omerr:  ldx #errom
error:  jmp (ierror)
error1: txa
        asl a
        tax
        lda errptr-2,x
        sta index
        lda errptr-1,x
        sta index+1
        jsr clrchn              ;CLOSE NON-TERMINAL CHANNEL.
        lda #0
        sta channl
        jsr crdo                ;OUTPUT CRLF.
        jsr outqst              ;PRINT A QUESTION MARK
        ldy #0
geterr: lda (index),y
        pha
        and #127                ;GET RID OF HIGH BIT.
        jsr outdo               ;OUTPUT IT.
        iny
        pla                     ;LAST CHAR OF MESSAGE?
        bpl geterr              ;NO. GO GET NEXT AND OUTPUT IT.
typerr: jsr stkini              ;RESET THE STACK AND FLAGS.
        lda #<err               ;GET PNTR TO " ERROR".
        ldy #>err
errfin: jsr strout              ;OUTPUT IT.
        ldy curlin+1
        iny                     ;WAS NUMBER 64000?
        beq ready               ;YES, DON'T TYPE LINE NUMBER.
        jsr inprt
ready:  lda #<reddy             ;SAY "READY".
        ldy #>reddy
        jsr strout
        lda #$80
        jsr setmsg              ;let the KERNAL say what it’s doing
main:   jmp (imain)
main0:  jsr inlin               ;GET A LINE FROM TERMINAL.
        stx txtptr
        sty txtptr+1
        jsr chrget
        tax                     ;SET ZERO FLAG BASED ON [A]
                                ;THIS DISTINGUISHES ":" AND 0
        beq main                ;IF BLANK LINE, GET ANOTHER.
        ldx #255                ;SET DIRECT LINE NUMBER.
        stx curlin+1
        bcc main1               ;IS A LINE NUMBER. NOT DIRECT.
        jsr crunch              ;COMPACTIFY.
        jmp gone                ;EXECUTE IT.
main1:  jsr linget              ;READ LINE NUMBER INTO "LINNUM".
        jsr crunch
        sty count               ;RETAIN CHARACTER COUNT.
        jsr fndlin
        bcc nodel               ;NO MATCH, SO DON'T DELETE.
        ldy #1
        lda (lowtr),y
        sta index1+1
        lda vartab
        sta index1
        lda lowtr+1             ;SET TRANSFER TO.
        sta index2+1
        lda lowtr
        dey
        sbc (lowtr),y           ;COMPUTE NEGATIVE LENGTH.
        clc
        adc vartab              ;COMPUTE NEW VARTAB.
        sta vartab
        sta index2              ;SET LOW OF TRANS TO.
        lda vartab+1
        adc #255
        sta vartab+1            ;COMPUTE HIGH OF VARTAB.
        sbc lowtr+1             ;COMPUTE NUMBER OF BLOCKS TO MOVE.
        tax
        sec
        lda lowtr
        sbc vartab              ;COMPUTE OFFSET.
        tay
        bcs qdect1              ;IF VARTAB.LE.LOWTR,
        inx                     ;DECR DUE TO CARRY, AND
        dec index2+1            ;DECREMENT STORE SO CARRY WORKS.
qdect1: clc
        adc index1
        bcc mloop
        dec index1+1
        clc                     ;FOR LATER ADCQ
mloop:  lda (index1),y
        sta (index2),y
        iny
        bne mloop               ;BLOCK DONE?
        inc index1+1
        inc index2+1
        dex
        bne mloop               ;DO ANOTHER BLOCK. ALWAYS.
nodel:  jsr runc                ;RESET ALL VARIABLE INFO SO GARBAGE
                                ;COLLECTION CAUSED BY REASON WILL WORK
        jsr lnkprg              ;FIX UP THE LINKS
        lda buf                 ;SEE IF ANYTHNG THERE
        beq main
        clc
        lda vartab
        sta hightr              ;SETUP HIGHTR.
        adc count               ;ADD LENGTH OF LINE TO INSERT.
        sta highds              ;THIS GIVES DEST ADDR.
        ldy vartab+1
        sty hightr+1            ;SAME FOR HIGH ORDERS.
        bcc nodelc
        iny
nodelc: sty highds+1
        jsr bltu
        lda linnum              ;POSITION THE BINARY LINE NUMBER
        ldy linnum+1
        sta buf-2
        sty buf-2+1
                                ;IN FRONT OF BUF
        lda strend
        ldy strend+1
        sta vartab
        sty vartab+1
        ldy count
        dey
stolop: lda buf-4,y
        sta (lowtr),y
        dey
        bpl stolop
fini:   jsr runc                ;DO CLEAR & SET UP STACK.
                                ;AND SET [TXTPTR] TO [TXTTAB]-1.
        jsr lnkprg              ;FIX UP PROGRAM LINKS
        jmp main
lnkprg: lda txttab              ;SET [INDEX] TO [TXTTAB].
        ldy txttab+1
        sta index
        sty index+1
        clc
;
; CHEAD GOES THROUGH PROGRAM STORAGE AND FIXES
; UP ALL THE LINKS. THE END OF EACH LINE IS FOUND
; BY SEARCHING FOR THE ZERO AT THE END.
; THE DOUBLE ZERO LINK IS USED TO DETECT THE END OF THE PROGRAM.
;
chead:  ldy #1
        lda (index),y           ;ARRIVED AT DOUBLE ZEROES?
        beq lnkrts
        ldy #4
czloop: iny                     ;THERE IS AT LEAST ONE BYTE.
        lda (index),y
        bne czloop              ;NO, CONTINUE SEARCHING.
        iny                     ;GO ONE BEYOND.
        tya
        adc index
        tax
        ldy #0
        sta (index),y
        lda index+1
        adc #0
        iny
        sta (index),y
        stx index
        sta index+1
        bcc chead               ;ALWAYS BRANCHES.
lnkrts: rts
;
; THIS IS THE LINE INPUT ROUTINE. The screen editor does the editing.
;
inlin:  ldx #0
inlinc: jsr bchin               ;GET A CHARACTER.
        cmp #13                 ;CARRIAGE RETURN?
        beq finin1              ;YES, FINISH UP.
        sta buf,x
        inx
        cpx #buflen
        bcc inlinc
        ldx #errls
        jmp error
finin1: jmp fininl              ;GO TO FININL FAR, FAR AWAY.
;
; ALL "RESERVED" WORDS ARE TRANSLATED INTO SINGLE
; BYTES WITH THE MSB ON. THIS SAVES SPACE AND TIME 
; BY ALLOWING FOR TABLE DISPATCH DURING EXECUTION.
; THEREFORE ALL STATEMENTS APPEAR TOGETHER IN THE
; RESERVED WORD LIST IN THE SAME ORDER THEY
; APPEAR IN STMDSP.
;
bufofs  = buf                   ;THE AMOUNT TO OFFSET THE LOW BYTE
                                ;OF THE TEXT POINTER TO GET TO BUF
                                ;AFTER TXTPTR HAS BEEN SETUP TO POINT INTO BUF
crunch: jmp (icrnch)
crnch1: ldx txtptr              ;SET SOURCE POINTER.
        ldy #4                  ;SET DESTINATION OFFSET.
        sty dores               ;ALLOW CRUNCHING.
kloop:  lda bufofs,x
        bpl cmpspc              ;GO LOOK AT SPACES.
        jmp ispi
        .fill 4                 ; (Programs know where everything after this is.)
                                ;ALWAYS GOES.
cmpspc: cmp #' '                ;IS IT A SPACE TO SAVE?
        beq stuffh              ;YES, GO SAVE IT.
        sta endchr              ;IF IT'S A QUOTE, THIS WILL
                                ;STOP LOOP WHEN OTHER QUOTE APPEARS.
        cmp #34                 ;QUOTE SIGN?
        beq strng               ;YES, DO SPECIAL STRING HANDLING.
        bit dores               ;TEST FLAG.
        bvs stuffh              ;NO CRUNCH, JUST STORE.
        cmp #'?'                ;A QMARK?
        bne kloop1
        lda #printk             ;YES, STUFF A "PRINT" TOKEN.
        bne stuffh              ;ALWAYS GO TO STUFFH.
kloop1: cmp #'0'                ;SKIP NUMERICS.
        bcc mustcr
        cmp #60                 ;":" AND ";" ARE ENTERED STRAIGHTAWAY.
        bcc stuffh
mustcr: sty bufptr              ;SAVE BUFFER POINTER.
        ldy #0                  ;LOAD RESLST POINTER.
        sty count               ;ALSO CLEAR COUNT.
        dey
        stx txtptr              ;SAVE TEXT POINTER FOR LATER USE.
        dex
reser:  iny
respul: inx
rescon: lda bufofs,x
        sec                     ;PREPARE TO SUBSTARCT.
        sbc reslst,y            ;CHARACTERS EQUAL?
        beq reser               ;YES, CONTINUE SEARCH.
        cmp #128                ;NO BUT MAYBE THE END IS HERE.
        bne nthis               ;NO, TRULY UNEQUAL.
        ora count
getbpt: ldy bufptr              ;GET BUFFER PNTR.
stuffh: inx
        iny
        sta buf-5,y
        lda buf-5,y
        beq crdone              ;NULL IMPLIES END OF LINE.
        sec                     ;PREPARE TO SUBSTARCT.
        sbc #':'                ;IS IT A ":"?
        beq colis               ;YES, ALLOW CRUNCHING AGAIN.
        cmp #datatk-':'         ;IS IT A DATATK?
        bne nodatt              ;NO, SEE IF IT IS REM TOKEN.
colis:  sta dores               ;SETUP FLAG.
nodatt: sec                     ;PREP TO SBCQ
        sbc #remtk-':'          ;REM ONLY STOPS ON NULL.
        bne kloop               ;NO, CONTINUE CRUNCHING.
        sta endchr              ;REM STOPS ONLY ON NULL, NOT : OR ".
str1:   lda bufofs,x
        beq stuffh              ;YES, END OF LINE, SO DONE.
        cmp endchr              ;END OF GOBBLE?
        beq stuffh              ;YES, DONE WITH STRING.
strng:  iny                     ;INCREMENT BUFFER POINTER.
        sta buf-5,y
        inx
        bne str1                ;PROCESS NEXT CHARACTER.
nthis:  ldx txtptr              ;RESTORE TEXT POINTER.
        inc count               ;INCREMENT RES WORD COUNT.
nthis1: iny
        lda reslst-1,y          ;GET RES CHARACTER.
        bpl nthis1              ;END OF ENTRY?
        lda reslst,y            ;YES. IS IT THE END?
        bne rescon              ;NO, TRY THE NEXT WORD.
        lda bufofs,x            ;YES, END OF TABLE. GET 1ST CHR.
        bpl getbpt              ;STORE IT AWAY (ALWAYS BRANCHES).
crdone: sta buf-3,y             ;SO THAT IF THIS IS A DIR STATEMENT
                                ;ITS END WILL LOOK LIKE END OF PROGRAM.
        dec txtptr+1
        lda #(buf&255)-1        ;MAKE TXTPTR POINT TO
        sta txtptr              ;CRUNCHED LINE.
listrt: rts                     ;RETURN TO CALLER.
;
; FNDLIN SEARCHES THE PROGRAM TEXT FOR THE LINE
; WHOSE NUMBER IS PASSED IN "LINNUM".
; THERE ARE TWO POSSIBLE RETURNS:
;
;	1) CARRY SET.
;	   LOWTR POINTS TO THE LINK FIELD IN THE LINE
;	   WHICH IS THE ONE SEARCHED FOR.
;
;	2) CARRY NOT SET.
;	   LINE NOT FOUND. [LOWTR] POINTS TO THE LINE IN THE
;	   PROGRAM GREATER THAN THE ONE SOUGHT AFTER.
;
fndlin: lda txttab              ;LOAD [X,A] WITH [TXTTAB]
        ldx txttab+1
fndlnc: ldy #1
        sta lowtr               ;STORE [X,A] INTO LOWTR
        stx lowtr+1
        lda (lowtr),y           ;SEE IF LINK IS 0
        beq flinrt
        iny
        iny
        lda linnum+1            ;COMP HIGH ORDERS OF LINE NUMBERS.
        cmp (lowtr),y
        bcc flnrts              ;NO SUCH LINE NUMBER.
        beq fndlo1
        dey
        bne affrts              ;ALWAYS BRANCH.
fndlo1: lda linnum
        dey
        cmp (lowtr),y           ;COMPARE LOW ORDERS.
        bcc flnrts              ;NO SUCH NUMBER.
        beq flnrts              ;GO TIT.
affrts: dey
        lda (lowtr),y           ;FETCH LINK.
        tax
        dey
        lda (lowtr),y
        bcs fndlnc              ;ALWAYS BRANCHES.
flinrt: clc                     ;C MAY BE HIGH.
flnrts: rts                     ;RETURN TO CALLER.
;
; THE "NEW" COMMAND CLEARS THE PROGRAM TEXT AS WELL
; AS VARIABLE SPACE.
;
scrath: bne flnrts              ;MAKE SURE THERE IS A TERMINATOR.
scrtch: lda #0                  ;GET A CLEARER.
        tay                     ;SET UP INDEX.
        sta (txttab),y          ;CLEAR	FIRST LINK.
        iny
        sta (txttab),y
        lda txttab
        clc
        adc #2
        sta vartab              ;SETUP [VARTAB].
        lda txttab+1
        adc #0
        sta vartab+1
runc:   jsr stxtpt
        lda #0                  ;SET ZERO FLAG
;
; THIS CODE IS FOR THE CLEAR COMMAND.
;
clear:  bne stkrts              ;SYNTAX ERROR IF NO TERMINATOR.
;
; CLEAR INITIALIZES THE VARIABLE AND
; ARRAY SPACE BY RESETING ARYTAB (THE END OF SIMPLE VARIABLE SPACE)
; AND STREND (THE END OF ARRAY STORAGE). IT FALLS INTO "STKINI"
; WHICH RESETS THE STACK. 
;
clearc: lda memsiz              ;FREE UP STRING SPACE.
        ldy memsiz+1
        sta fretop
        sty fretop+1
        jsr clall
                                ;CLOSE ALL OPEN FILES.
        lda vartab              ;LIBERATE THE
        ldy vartab+1
        sta arytab              ;VARIABLES AND
        sty arytab+1
        sta strend              ;ARRAYS.
        sty strend+1
fload:  jsr restor              ;RESTORE DATA.
;
; STKINI RESETS THE STACK POINTER ELIMINATING
; GOSUB AND FOR CONTEXT. STRING TEMPORARIES ARE FREED
; UP, SUBFLG IS RESET. CONTINUING IS PROHIBITED.
; AND A DUMMY ENTRY IS LEFT AT THE BOTTOM OF THE STACK SO "FNDFOR" WILL ALWAYS
; FIND A NON-"FOR" ENTRY AT THE BOTTOM OF THE STACK.
;
stkini: ldx #tempst             ;INITIALIZE STRING TEMPORARIES.
        stx temppt
        pla                     ;SETUP RETURN ADDRESS.
        tay
        pla
        ldx #stkend-257
        txs
        pha
        tya
        pha
        lda #0
        sta oldtxt+1            ;DISALLOWING CONTINUING
        sta subflg              ;ALLOW SUBSCRIPTS.
stkrts: rts
stxtpt: clc
        lda txttab
        adc #255
        sta txtptr
        lda txttab+1
        adc #255
        sta txtptr+1            ;SETUP TEXT POINTER.
        rts
; ----- The "list" command -----
list:   bcc golst               ;IT IS A DIGIT.
        beq golst               ;IT IS A TERMINATOR.
        cmp #minutk             ;DASH PRECEDING?
        bne stkrts              ;NO, SO SYNTAX ERROR.
golst:  jsr linget              ;GET LINE NUMBER INTO NUMLIN.
        jsr fndlin              ;FIND LINE .GE. [NUMLIN].
        jsr chrgot              ;GET LAST CHARACTER.
        beq lstend              ;IF END OF LINE, # IS THE END.
        cmp #minutk             ;DASH?
        bne flnrts              ;IF NOT, SYNTAX ERROR.
        jsr chrget              ;GET NEXT CHAR.
        jsr linget              ;GET END #.
        bne flnrts              ;IF NOT TERMINATOR, ERROR.
lstend: pla
        pla                     ;GET RID OF "NEWSTT" RTS ADDR.
        lda linnum              ;SEE IF IT WAS EXISTENT.
        ora linnum+1
        bne list4               ;IT WAS TYPED.
        lda #255
        sta linnum
        sta linnum+1            ;MAKE IT HUGE.
list4:  ldy #1
        sty dores
        lda (lowtr),y           ;IS LINK ZERO?
        beq grody               ;YES, GO TO READY.
        jsr iscntc
                                ;LISTEN FOR CONT-C.
        jsr crdo                ;PRINT CRLF TO START WITH.
        iny
        lda (lowtr),y
        tax
        iny
        lda (lowtr),y           ;GET LINE NUMBER.
        cmp linnum+1            ;SEE IF BEYOND LAST.
        bne tstdun              ;GO DETERMINE RELATION.
        cpx linnum              ;WAS EQUAL SO TEST LOW ORDER.
        beq typlin              ;EQUAL, SO LIST IT.
tstdun: bcs grody               ;IF LINE IS GR THAN LAST, THEN DUNE.
typlin: sty lstpnt
        jsr linprt              ;PRINT AS INT WITHOUT LEADING SPACE.
        lda #' '                ;ALWAYS PRINT SPACE AFTER NUMBER.
prit4:  ldy lstpnt              ;GET POINTER TO LINE BACK.
        and #127
ploop:  jsr outdo               ;PRINT CHAR.
        cmp #34
        bne ploop1
        lda dores
        eor #$FF
        sta dores
                                ;IF QUOTE, COMPLEMENT FLAG.
ploop1: iny
        beq grody               ;IF WE HAVE PRINTED 256 CHARACTERS
                                ;THE PROGRAM MUST BE MISFORMATED IN
                                ;MEMORY DUE TO A BAD LOAD OR BAD
                                ;HARDWARE. LET THE GUY RECOVER
        lda (lowtr),y           ;GET NEXT CHAR. IS IT ZERO?
        bne qplop               ;YES. END OF LINE.
        tay
        lda (lowtr),y
        tax
        iny
        lda (lowtr),y
        stx lowtr
        sta lowtr+1
        bne list4               ;BRANCH IF SOMETHING TO LIST.
grody:  jmp ready
                                ;IS IT A TOKEN?
qplop:  jmp (iqplop)
qplop1: bpl ploop               ;NO, HEAD FOR PRINTER.
        cmp #pi
        beq ploop
        bit dores               ;INSIDE QUOTE MARKS?
        bmi ploop
                                ;YES, JUST TYPE THE CHARACTER.
        sec
        sbc #127                ;GET RID OF SIGN BIT AND ADD 1.
        tax                     ;MAKE IT A COUNTER.
        sty lstpnt              ;SAVE POINTER TO LINE.
        ldy #255                ;LOOK AT RES'D WORD LIST.
resrch: dex                     ;IS THIS THE RES'D WORD?
        beq prit3               ;YES, GO TOSS IT UP..
rescr1: iny
        lda reslst,y            ;END OF ENTRY?
        bpl rescr1              ;NO, CONTINUE PASSING.
        bmi resrch
prit3:  iny
        lda reslst,y
        bmi prit4               ;END OF RESERVED WORD.
        jsr outdo               ;PRINT IT.
        bne prit3               ;END OF ENTRY? NO, TYPE REST.
; ----- The "for" statement -----
;
; A "FOR" ENTRY ON THE STACK HAS THE FOLLOWING FORMAT:
;
; LOW ADDRESS
;	TOKEN (FORTK) 1 BYTE
;	A POINTER TO THE LOOP VARIABLE 2 BYTES
;	THE STEP 4+ADDPRC BYTES
;	A BYTE REFLECTING THE SIGN OF THE INCREMENT 1 BYTE
;	THE UPPER VALUE 4+ADDPRC BYTES
;	THE LINE NUMBER OF THE "FOR" STATEMENT 2 BYTES
;	A TEXT POINTER INTO THE "FOR" STATEMENT 2 BYTES
; HIGH ADDRESS
;
; TOTAL 16+2*ADDPRC BYTES.
;
for:    lda #128                ;DON'T RECOGNIZE
        sta subflg              ;SUBSCRIPTED VARIABLES.
        jsr let                 ;READ THE VARIABLE AND ASSIGN IT
                                ;THE CORRECT INITIAL VALUE AND STORE
                                ;A POINTER TO THE VARIABLE IN VARPNT.
        jsr fndfor              ;PNTR IS IN VARPNT, AND FORPNT.
        bne notol               ;IF NO MATCH, DON'T ELIMINATE ANYTHING.
        txa                     ;MAKE IT ARITHMETICAL.
        adc #forsiz-3           ;ELIMINATE ALMOST ALL.
        tax                     ;NOTE C=1, THEN PLA, PLA.
        txs                     ;MANIFEST.
notol:  pla                     ;GET RID OF NEWSTT RETURN ADDRESS
        pla                     ;IN CASE THIS IS A TOTALLY NEW ENTRY.
        lda #8+addprc
        jsr getstk              ;MAKE SURE 16 BYTES ARE AVAILABLE.
        jsr datan               ;GET A COUNT IN [Y] OF THE NUMBER OF
                                ;CHACRACTERS LEFT IN THE "FOR" STATEMENT
;[TXTPTR] IS UNAFFECTED.
        clc                     ;PREP TO ADD.
        tya                     ;SAVE IT FOR PUSHING.
        adc txtptr
        pha
        lda txtptr+1
        adc #0
        pha
        lda curlin+1            ;PUT LINE NUMBER ON STACK.
        pha
        lda curlin
        pha
        lda #totk               ;"TO" IS NECESSARY.
        jsr synchr
        jsr chknum              ;VALUE MUST BE A NUMBER.
        jsr frmnum              ;GET UPPER VALUE INTO FAC.
        lda facsgn              ;PACK FAC.
        ora #127
        and facho
        sta facho               ;SET PACKED SIGN BIT.
        lda #<ldfone
        ldy #>ldfone
        sta index1
        sty index1+1
        jmp forpsh              ;PUT FAC ONTO STACK, PACKED.
ldfone: lda #<fone              ;PUT 1.0 INTO FAC.
        ldy #>fone
        jsr movfm
        jsr chrgot
        cmp #steptk             ;A STEP IS GIVEN?
        bne oneon               ;NO. ASSUME 1.0.
        jsr chrget              ;YES. ADVANCE POINTER.
        jsr frmnum              ;READ THE STEP.
oneon:  jsr sign                ;GET SIGN IN ACCA.
        jsr pushf               ;PUSH FAC ONTO STACK (THRU A).
        lda forpnt+1            ;PUT PNTR TO VARIABLE ON STACK.
        pha
        lda forpnt
        pha
nxtcon: lda #fortk              ;PUT A FORTK ONTO STACK.
        pha
;	BNEA	NEWSTT		;SIMULATE BNE TO NEWSTT. JUST FALL IN.
; ----- New statement fetcher -----
;
; BACK HERE FOR NEW STATEMENT. CHARACTER POINTED TO BY TXTPTR
; IS ":" OR END-OF-LINE. THE ADDRESS OF THIS LOC IS LEFT
; ON THE STACK WHEN A STATEMENT IS EXECUTED SO THAT
; IT CAN MERELY DO A RTS WHEN IT IS DONE.
;
newstt:
        jsr iscntc
                                ;LISTEN FOR CONTROL-C.
        lda txtptr              ;LOOK AT CURRENT CHARACTER.
        ldy txtptr+1
        cpy #>buf
        nop
                                ;SEE IF IT WAS DIRECT BY CHECK FOR BUF'S PAGE NUMBER
        beq dircon
        sta oldtxt              ;SAVE IN CASE OF RESTART BY INPUT.
        sty oldtxt+1
dircon:
        ldy #0
        lda (txtptr),y
        bne morsts              ;NOT NULL -- CHECK WHAT IT IS
        ldy #2                  ;LOOK AT LINK.
        lda (txtptr),y          ;IS LINK 0?
        clc                     ;CLEAR CARRY FOR ENDCON AND MATH THAT FOLLOWS
        bne *+5                 ;YES - RAN OFF THE END.
        jmp endcon
        iny                     ;PUT LINE NUMBER IN CURLIN.
        lda (txtptr),y
        sta curlin
        iny
        lda (txtptr),y
        sta curlin+1
        tya
        adc txtptr
        sta txtptr
        bcc gone
        inc txtptr+1
gone:   jmp (igone)
gone1:  jsr chrget              ;GET THE STATEMENT TYPE.
        jsr gone3
        jmp newstt
gone3:  beq iscrts              ;IF TERMINATOR, TRY AGAIN.
                                ;NO NEED TO SET UP CARRY SINCE IT WILL
                                ;BE ON IF NON-NUMERIC AND NUMERICS
                                ;WILL CAUSE A SYNTAX ERROR LIKE THEY SHOULD
gone2:  sbc #endtk              ;" ON ... GOTO AND GOSUB" COME HERE.
        bcc glet
        cmp #scratk-endtk+1
        bcs snerrx              ;SOME RES'D WORD BUT NOT
                                ;A STATEMENT RES'D WORD.
        asl a                   ;MULTIPLY BY TWO.
        tay                     ;MAKE AN INDEX.
        lda stmdsp+1,y
        pha
        lda stmdsp,y
        pha                     ;PUT DISP ADDR ONTO STACK.
        jmp chrget
glet:   jmp let                 ;MUST BE A LET
morsts: cmp #':'
        beq gone                ;IF A ":" CONTINUE STATEMENT
snerr1: jmp snerr               ;NEITHER 0 OR ":" SO SYNTAX ERROR
snerrx: cmp #gotk-endtk
        bne snerr1
        jsr chrget              ;READ IN THE CHARACTER AFTER "GO "
        lda #totk
        jsr synchr
        jmp goto
; ----- Restore,stop,end,continue,null,clear -----
restor: sec
        lda txttab
        sbc #1
        ldy txttab+1
        bcs resfin
        dey
resfin: sta datptr              ;READ FINISHES COME TO "RESFIN".
        sty datptr+1
iscrts: rts
                                ;WAS IT A CONTROL-C??
; LISTEN FOR THE STOP KEY.
iscntc: jsr stop1
stop:   bcs stopc               ;MAKE [C] NONZERO AS A FLAG.
end:    clc
stopc:  bne contrt              ;RETURN IF NOT CONT-C OR
                                ;IF NO TERMINATOR FOR STOP OR END.
;[C]=0 SO WILL NOT PRINT "BREAK".
        lda txtptr
        ldy txtptr+1
        ldx curlin+1
        inx
        beq diris
        sta oldtxt
        sty oldtxt+1
stpend: lda curlin
        ldy curlin+1
        sta oldlin
        sty oldlin+1
diris:  pla                     ;POP OFF NEWSTT ADDR.
        pla
endcon: lda #<brktxt
        ldy #>brktxt
        bcc gordy               ;CARRY CLEAR SO DON'T PRINT "BREAK".
        jmp errfin
gordy:  jmp ready               ;TYPE "READY".
cont:   bne contrt              ;MAKE SURE THERE IS A TERMINATOR.
        ldx #errcn              ;CONTINUE ERROR.
        ldy oldtxt+1            ;A STORED TXTPTR OF ZERO IS SETUP
                                ;BY STKINI AND INDICATES THERE IS
                                ;NOTHING TO CONTINUE.
        bne *+5                 ;"STOP", "END", TYPING CRLF TO
        jmp error
                                ;"INPUT" AND  ^C SETUP OLDTXT.
        lda oldtxt
        sta txtptr
        sty txtptr+1
        lda oldlin
        ldy oldlin+1
        sta curlin
        sty curlin+1
contrt: rts                     ;RETURN TO CALLER.
; ----- Load and save subroutines -----
                                ;RELINK THE PROGRAM
; ----- Run,goto,gosub,return -----
run:    php
        lda #0
        jsr setmsg              ;what a program does, it does quietly
        plp
        bne *+5                 ;IF NO LINE # ARGUMENT.
        jmp runc
        jsr clearc              ;CLEAN UP -- RESET THE STACK.
        jmp runc2               ;MUST REPLACE RTS ADDR.
;
; A GOSUB ENTRY ON THE STACK HAS THE FOLLOWING FORMAT:
;
; LOW ADDRESS:
;	THE GOSUTK ONE BYTE
;	THE LINE NUMBER OF THE GOSUB STATEMENT TWO BYTES
;	A POINTER INTO THE TEXT OF THE GOSUB TWO BYTES
;
; HIGH ADDRESS.
;
; TOTAL FIVE BYTES.
;
gosub:  lda #3
        jsr getstk              ;MAKE SURE THERE IS ROOM.
        lda txtptr+1            ;PUSH ON THE TEXT POINTER.
        pha
        lda txtptr
        pha
        lda curlin+1            ;PUSH ON THE CURRENT LINE NUMBER.
        pha
        lda curlin
        pha
        lda #gosutk
        pha                     ;PUSH ON A GOSUB TOKEN.
runc2:  jsr chrgot              ;GET CHARACTER AND SET CODES FOR LINGET.
        jsr goto                ;USE RTS SCHEME TO "NEWSTT".
        jmp newstt
goto:   jsr linget              ;PICK UP THE LINE NUMBER IN "LINNUM".
        jsr remn                ;SKIP TO END OF LINE.
        lda curlin+1
        cmp linnum+1
        bcs luk4it
        tya
        sec
        adc txtptr
        ldx txtptr+1
        bcc lukall
        inx
        bcs lukall              ;ALWAYS GOES.
luk4it: lda txttab
        ldx txttab+1
lukall: jsr fndlnc              ;[X,A] ARE ALL SET UP.
qfound: bcc userr               ;GOTO LINE IS NONEXISTANT.
        lda lowtr
        sbc #1
        sta txtptr
        lda lowtr+1
        sbc #0
        sta txtptr+1
gorts:  rts                     ;PROCESS THE STATEMENT.
;
; "RETURN" RESTORES THE LINE NUMBER AND TEXT PNTR FROM THE STACK
; AND ELIMINATES ALL THE "FOR" ENTRIES IN FRONT OF THE "GOSUB" ENTRY.
;
        .org $C8D2
return: bne gorts               ;NO TERMINATOR=BLOW HIM UP.
        lda #255
        sta forpnt+1            ;MAKE SURE THE VARIABLE'S PNTR
                                ;NEVER GETS MATCHED.
        jsr fndfor              ;GO PAST ALL THE "FOR" ENTRIES.
        txs
        cmp #gosutk             ;RETURN WITHOUT GOSUB?
        beq retu1
        ldx #errrg
        .byte $2C
userr:  ldx #errus              ;NO MATCH SO "US" ERROR.
        jmp error               ;YES.
snerr2: jmp snerr
retu1:  pla                     ;REMOVE GOSUTK.
        pla                     ;GET LINE NUMBER "GOSUB" WAS FROM.
        sta curlin
        pla
        sta curlin+1
        pla                     ;GET TEXT PNTR FROM "GOSUB".
        sta txtptr
        pla
        sta txtptr+1
data:   jsr datan               ;SKIP TO END OF STATEMENT,
                                ;SINCE WHEN "GOSUB" STUCK THE TEXT  PNTR
                                ;ONTO THE STACK, THE LINE NUMBER ARG
                                ;HADN'T BEEN READ YET.
addon:  tya
        clc
        adc txtptr
        sta txtptr
        bcc remrts
        inc txtptr+1
remrts: rts                     ;"NEWSTT" RTS ADDR IS STILL THERE.
datan:  ldx #':'                ;"DATA" TERMINATES ON ":" AND NULL.
        .byte $2C
remn:   ldx #0                  ;THE ONLY TERMINATOR IS NULL.
        stx charac              ;PRESERVE IT.
        ldy #0                  ;THIS MAKES CHARAC=0 AFTER SWAP.
        sty endchr
exchqt: lda endchr
        ldx charac
        sta charac
        stx endchr
remer:  lda (txtptr),y
        beq remrts              ;NULL ALWAYS TERMINATES.
        cmp endchr              ;IS IT THE OTHER TERMINATOR?
        beq remrts              ;YES, IT'S FINISHED.
        iny                     ;PROGRESS TO NEXT CHARACTER.
        cmp #34                 ;IS IT A QUOTE?
        bne remer               ;NO, JUST CONTINUE.
        beq exchqt              ;YES, TIME TO TRADE.
; ----- "if ... then" code -----
if:     jsr frmevl              ;EVALUATE A FORMULA.
        jsr chrgot              ;GET CURRENT CHARACTER.
        cmp #gototk             ;IS TERMINATING CHARACTER A GOTOTK?
        beq okgoto              ;YES.
        lda #thentk             ;NO, IT MUST BE "THEN".
        jsr synchr
okgoto: lda facexp              ;0=FALSE. ALL OTHERS TRUE.
        bne docond              ;TRUE !
rem:    jsr remn                ;SKIP REST OF STATEMENT.
        beq addon               ;WILL ALWAYS BRANCH.
docond: jsr chrgot              ;TEST CURRENT CHARACTER.
        bcs doco                ;IF A NUMBER, GOTO IT.
        jmp goto
doco:   jmp gone3               ;INTERPRET NEW STATEMENT.
; ----- "on ... go to ..." code -----
ongoto: jsr getbyt              ;GET VALUE IN FACLO.
        pha                     ;SAVE FOR LATER.
        cmp #gosutk             ;AN "ON ... GOSUB" PERHAPS?
        beq onglop              ;YES.
snerr3: cmp #gototk             ;MUST BE "GOTOTK".
        bne snerr2
onglop: dec faclo
        bne onglp1              ;SKIP ANOTHER LINE NUMBER.
        pla                     ;GET DISPATCH CHARACTER.
        jmp gone2
onglp1: jsr chrget              ;ADVANCE AND SET CODES.
        jsr linget
        cmp #44                 ;IS IT A COMMA?
        beq onglop
        pla                     ;REMOVE STACK ENTRY (TOKEN).
ongrts: rts                     ;EITHER END-OF-LINE OR SYNTAX ERROR.
; ----- Linget -- read a line number into linnum -----
;
; "LINGET" READS A LINE NUMBER FROM THE CURRENT TEXT POSITION.
;
; LINE NUMBERS RANGE FROM 0 TO 64000-1.
;
; THE ANSWER IS RETURNED IN "LINNUM".
; "TXTPTR" IS UPDATED TO POINT TO THE TERMINATING CHARCTER
; AND [A] = THE TERMINATING CHARACTER WITH CONDITION
; CODES SET UP TO REFLECT ITS VALUE.
;
linget: ldx #0
        stx linnum              ;INITIALIZE LINE NUMBER TO ZERO.
        stx linnum+1
morlin: bcs ongrts              ;IT IS NOT A DIGIT.
        sbc #'0'-1              ;-1 SINCE C=0.
        sta charac              ;SAVE CHARACTER.
        lda linnum+1
        sta index
        cmp #25                 ;LINE NUMBER WILL BE .LT. 64000?
        bcs snerr3
        lda linnum
        asl a                   ;MULTIPLY BY 10.
        rol index
        asl a
        rol index
        adc linnum
        sta linnum
        lda index
        adc linnum+1
        sta linnum+1
        asl linnum
        rol linnum+1
        lda linnum
        adc charac              ;ADD IN DIGIT.
        sta linnum
        bcc nxtlgc
        inc linnum+1
nxtlgc: jsr chrget
        jmp morlin
; ----- "let" code -----
        .org $C9A5
let:    jsr ptrget              ;GET PNTR TO VARIABLE INTO "VARPNT".
        sta forpnt              ;PRESERVE POINTER.
        sty forpnt+1
        lda #equltk             ;"=" IS NECESSARY.
        jsr synchr
        lda intflg              ;SAVE FOR LATER.
        pha
        lda valtyp              ;RETAIN THE VARIABLE'S VALUE TYPE.
        pha
        jsr frmevl              ;GET VALUE OF FORMULA INTO "FAC".
        pla
        rol a                   ;CARRY SET FOR STRING, OFF FOR
                                ;NUMERIC.
        jsr chkval              ;MAKE SURE "VALTYP" MATCHES CARRY.
                                ;AND SET ZERO FLAG FOR NUMERIC.
        bne copstr              ;IF NUMERIC, COPY IT.
copnum:
        pla                     ;GET NUMBER TYPE.
qintgr: bpl copflt              ;STORE A FLTING NUMBER.
        jsr round               ;ROUND INTEGER.
        jsr ayint               ;MAKE 2-BYTE NUMBER.
        ldy #0
        lda facmo               ;GET HIGH.
        sta (forpnt),y          ;STORE IT.
        iny
        lda faclo               ;GET LOW.
        sta (forpnt),y
        rts
copflt: jmp movvf               ;PUT NUMBER @FORPNT.
copstr:
        pla
                                ;IF STRING, NO INTFLG.
inpcom:
        ldy forpnt+1            ;TI$?
        cpy #>zero              ;ONLY TI$ CAN BE THIS ON ASSIG.
        bne getspt              ; WAS NOT TI$.
        jsr frefac              ;WE WONT NEEDIT.
        cmp #6                  ;LENGTH CORRECT?
        bne fcerr2
        ldy #0                  ;YES. DO SETUP.
        sty facexp              ;ZERO FAC TO START WITH.
        sty facsgn
timelp: sty fbufpt              ;SAVE POSOTION.
        jsr timnum              ;GET A DIGIT.
        jsr mul10               ;WHOLE QTY BY 10.
        inc fbufpt
        ldy fbufpt
        jsr timnum
        jsr movaf
        tax                     ;IF NUM=0 THEN NO MULT.
        beq noml6               ;IF =0, GO TIT.
        inx                     ;MULT BY TWO.
        txa
        jsr finml6              ;ADD IN AND MULT BY 2 GIVES *6.
noml6:  ldy fbufpt
        iny
        cpy #6                  ;DONE ALL SIX?
        bne timelp
        jsr mul10               ;ONE LAST TIME.
        jsr qint                ;SHIFT IT OVER TO THE RIGHT.
        ldx facmo
        ldy facmoh
        lda faclo
        jmp settim
timnum: lda (index),y           ;INDEX SET UP BY FREFAC.
        jsr qnum
        bcc gotnum
fcerr2: jmp fcerr               ;MUST BE NUMERIC STRING.
gotnum: sbc #'0'-1              ;C IS OFF.
        jmp finlog
                                ;ADD IN DIGIT TO FAC.
getspt: ldy #2                  ;GET PNTR TO DESCRIPTOR.
        lda (facmo),y
        cmp fretop+1            ;SEE IF IT POINTS INTO STRING SPACE.
        bcc dntcpy              ;IF [FRETOP],GT.[2&3,FACMO], DON'T COPY.
        bne qvaria              ;IT IS LESS.
        dey
        lda (facmo),y
        cmp fretop              ;COMPARE LOW ORDERS.
        bcc dntcpy
qvaria: ldy faclo
        cpy vartab+1            ;IF [VARTAB].GT.[FACMO], DON'T COPY.
        bcc dntcpy
        bne copy                ;IT IS LESS.
        lda facmo
        cmp vartab              ;COMPARE LOW ORDERS.
        bcs copy
dntcpy: lda facmo
        ldy facmo+1
        jmp copyzc
copy:   ldy #0
        lda (facmo),y
        jsr strini              ;GET ROOM TO COPY STRING INTO.
        lda dscpnt              ;GET POINTER TO OLD DESCRIPTOR, SO
        ldy dscpnt+1
        sta strng1              ;MOVINS CAN FIND STRING.
        sty strng1+1
        jsr movins              ;COPY IT.
        lda #<dsctmp            ;GET POINTER TO OLD DESCRIPTOR.
        ldy #>dsctmp
copyzc: sta dscpnt              ;REMEMBER POINTER TO DESCRIPTOR.
        sty dscpnt+1
        jsr fretms              ;FREE UP THE TEMPORARY WITHOUT
                                ;FREEING UP ANY STRING SPACE.
        ldy #0
        lda (dscpnt),y
        sta (forpnt),y
        iny                     ;POINT TO STRING PNTR.
        lda (dscpnt),y
        sta (forpnt),y
        iny
        lda (dscpnt),y
        sta (forpnt),y
        rts
; ----- Print code -----
        .org $CA80
printn: jsr cmd                 ;DOCMD
        jmp iodone              ;RELEASE CHANNEL.
cmd:    jsr getbyt
        beq saveit
        lda #44                 ;COMMA?
        jsr synchr
saveit: php
        jsr bchko               ;CHECK AND OPEN OUTPUT CHANNL.
        stx channl              ;CHANNL TO OUTPUT ON.
        plp                     ;GET STATUS BACK.
        jmp print
strdon: jsr strprt
newchr: jsr chrgot              ;REGET LAST CHARACTER.
        .org $CAA0
print:  beq crdo                ;TERMINATOR SO TYPE CRLF.
printc: beq prtrts              ;HERE AFTER SEEING TAB(X) OR , OR ;
                                ;IN WHICH CASE A TERMINATOR DOES NOT
                                ;MEAN TYPE A CRLF BUT JUST RTS.
        cmp #tabtk              ;TAB FUNCTION?
        beq taber               ;YES.
        cmp #spctk              ;SPACE FUNCTION?
        clc
        beq taber
        cmp #44                 ;A COMMA?
        beq comprt              ;YES.
        cmp #59                 ;A SEMICOLON?
        beq notabr              ;YES.
        jsr frmevl              ;EVALUATE THE FORMULA.
        bit valtyp              ;A STRING?
        bmi strdon              ;YES.
        jsr fout
        jsr strlit              ;BUILD DESCRIPTOR.
                                ;YES, TYPE CRLF FIRST.
linchk: jsr strprt              ;PRINT THE NUMBER.
        jsr outspc              ;PRINT A SPACE
        bne newchr              ;ALWAYS GOES.
        .org $CACA
fininl: lda #0
        sta buf,x
        ldx #<buf-1
        ldy #>buf-1
                                ;SETUP POINTER.
        lda channl              ;NO CRDO IF NOT TERMINAL.
        bne prtrts
        .org $CAD7
crdo:   lda #13
        jsr outdo
        bit channl              ;a file from 128 up gets line feeds too
        bpl crfin
        lda #10
        jsr outdo
crfin:  eor #255
prtrts: rts
        .org $CAE8
comprt: jsr column
        sec
morco1: sbc #clmwid             ;GET [A] MODULUS CLMWID.
        bcs morco1
        eor #255                ;FILL PRINT POS OUT TO EVEN CLMWID SO
        adc #1
        bne aspac               ;PRINT [A] SPACES.
taber:  php
        jsr column
        sta trmpos
        plp
        php                     ;REMEMBER IF SPC OR TAB FUNCTION.
        jsr gtbytc              ;GET VALUE INTO ACCX.
        cmp #41
        bne snerr4
        plp
        bcc xspac               ;PRINT [X] SPACES.
        txa
        sbc trmpos
        bcc notabr              ;NEGATIVE, DON'T PRINT ANY.
aspac:  tax
xspac:  inx
xspac2: dex                     ;DECREMENT THE COUNT.
        bne xspac1
notabr: jsr chrget              ;REGET LAST CHARACTER.
        jmp printc              ;DON'T CALL CRDO.
xspac1: jsr outspc
        bne xspac2
;
; PRINT THE STRING POINTED TO BY [Y,A] WHICH ENDS WITH A ZERO.
; IF THE STRING IS BELOW DSCTMP IT WILL BE COPIED INTO STRING SPACE.
;
        .org $CB1E
strout: jsr strlit              ;GET A STRING LITERAL.
;
; PRINT THE STRING WHOSE DESCRIPTOR IS POINTED TO BY FACMO.
;
strprt: jsr frefac              ;RETURN TEMP POINTER.
        tax                     ;PUT COUNT INTO COUNTER.
        ldy #0
        inx                     ;MOVE ONE AHEAD.
strpr2: dex
        beq prtrts              ;ALL DONE.
        lda (index),y           ;PNTR TO ACT STRNG SET BY FREFAC.
        jsr outdo
        iny
        cmp #13
        bne strpr2
        jsr crfin               ;TYPE REST OF CARRIAGE RETURN.
        jmp strpr2              ;AND ON AND ON.
;
; OUTDO OUTPUTS THE CHARACTER IN ACCA, USING CNTWFL
; (SUPPRESS OR NOT), TRMPOS (PRINT HEAD POSITION),
; TIMING, ETCQ. NO REGISTERS ARE CHANGED.
;
        .org $CB3B
outspc:
        lda channl
        beq crtskp
        lda #' '
        .byte $2C
crtskp: lda #29
                                ;COMMODORE'S SKIP CHARACTER.
        .byte $2C
outqst: lda #'?'
outdo:  jsr bchout
outrts: and #255                ;SET Z=0.
getrts: rts
; ----- Input and read code -----
;
; HERE WHEN THE DATA THAT WAS TYPED IN OR IN "DATA" STATEMENTS
; IS IMPROPERLY FORMATTED. FOR "INPUT" WE START AGAIN.
; FOR "READ" WE GIVE A SYNTAX ERROR AT THE DATA LINE.
;
        .org $CB4D
trmnok: lda inpflg
        beq trmno1              ;IF INPUT TRY AGAIN.
        bmi getdtl
        ldy #255                ;MAKE IT LOOK DIRECT.
        bne stcurl              ;ALWAYS GOES.
getdtl:
        lda datlin              ;GET DATA LINE NUMBER.
        ldy datlin+1
stcurl: sta curlin              ;MAKE IT CURRENT LINE.
        sty curlin+1
snerr4: jmp snerr
trmno1:
        lda channl              ;IF NOT TERMINAL, GIVE BAD DATA.
        beq doagin
        ldx #errbd
        jmp error
doagin: lda #<tryagn
        ldy #>tryagn
        jsr strout              ;PRINT "?REDO FROM START".
        lda oldtxt              ;POINT AT START
        ldy oldtxt+1
        sta txtptr              ;OF THIS CURRENT LINE.
        sty txtptr+1
        rts                     ;GO TO "NEWSTT".
        .org $CB7B
get:    jsr errdir              ;DIRECT IS NOT OK.
        cmp #'#'                ;SEE IF "GET#".
        bne gettty              ;NO, JUST GET TTY INPUT.
        jsr chrget              ;MOVE UP TO NEXT BYTE.
        jsr getbyt              ;GET CHANNEL INTO X
        lda #44                 ;COMMA?
        jsr synchr
        jsr bchki               ;GET CHANNEL OPEN FOR INPUT.
        stx channl
gettty: ldx #<buf+1             ;POINT TO 0.
        ldy #>buf+1
        lda #0                  ;TO STUFF AND TO POINT.
        sta buf+1
                                ;ZERO IT.
        lda #64                 ;TURN ON V-BIT.
        jsr inpco1              ;DO THE GET.
        ldx channl
        bne iorele
                                ;RELEASE.
        rts
        .org $CBA5
inputn: jsr getbyt              ;GET CHANNEL NUMBER.
        lda #44                 ;A COMMA?
        jsr synchr
        jsr bchki               ;GO WHERE COMMODORE CHECKS IN OPEN.
        stx channl
        jsr notqti              ;DO INPUT TO VARIABLES.
iodone: lda channl              ;RELEASE CHANNEL.
iorele: jsr clrchn
        ldx #0                  ;RESET CHANNEL TO TERMINAL.
        stx channl
        rts
input:  cmp #34                 ;A QUOTE?
        bne notqti              ;NO MESSAGE.
        jsr strtxt              ;LITERALIZE THE STRING IN TEXT
        lda #59                 ;MUST END WITH SEMICOLON.
        jsr synchr
        jsr strprt              ;PRINT IT OUT.
notqti: jsr errdir              ;USE COMMON ROUTINE SINCE DEF DIRECT
        lda #44                 ;GET COMMA.
        sta buf-1
                                ;IS ALSO ILLEGAL.
getagn: jsr qinlin              ;TYPE "?" AND INPUT A LINE OF TEXT.
        lda channl
        beq bufful
        jsr readst              ;GET STATUS BYTE.
        and #2
        beq bufful              ;A-OK.
        jsr iodone              ;BAD. CLOSE CHANNEL.
        jmp data                ;SKIP REST OF INPUT.
bufful:
        lda buf                 ;ANYTHING INPUT?
        bne inpcon              ;YES, CONTINUE.
        lda channl              ;BLANK LINE MEANS GET ANOTHER.
        bne getagn
                                ;IF NOT TERMINAL.
        jmp data                ;just RETURN: leave the variable as it is
        .org $CBF9
qinlin:
        lda channl
        bne ginlin
        jsr outqst
        jsr outspc
ginlin: jmp inlin
read:   ldx datptr              ;GET LAST DATA LOCATION.
        ldy datptr+1
        .byte $A9               ;LDAI TYA TO MAKE IT NONZERO.
        tya
        .byte $2C
inpcon: lda #0
                                ;SET FLAG THAT THIS IS INPUT
inpco1: sta inpflg              ;STORE THE FLAG.
;
; IN THE PROCESSING OF DATA AND READ STATEMENTS:
; ONE POINTER POINTS TO THE DATA (IE, THE NUMBERS BEING FETCHED)
; AND ANOTHER POINTS TO THE LIST OF VARIABLES.
;
; THE POINTER INTO THE DATA ALWAYS STARTS POINTING TO A
; TERMINATOR -- A , : OR END-OF-LINE.
;
; AT THIS POINT TXTPTR POINTS TO LIST OF VARIABLES AND
; [Y,X] POINTS TO DATA OR INPUT LINE.
;
        stx inpptr
        sty inpptr+1
inloop: jsr ptrget              ;READ VARIABLE LIST.
        sta forpnt              ;SAVE POINTER FOR "LET" STRING STUFFING.
        sty forpnt+1
                                ;RETURNS PNTR TOP VAR IN VARPNT.
        lda txtptr              ;SAVE TEXT PNTR.
        ldy txtptr+1
        sta vartxt
        sty vartxt+1
        ldx inpptr
        ldy inpptr+1
        stx txtptr
        sty txtptr+1
        jsr chrgot              ;GET IT AND SET Z IF TERM.
        bne datbk1
        bit inpflg
        bvc qdata
        jsr bgetin              ;DON'T WANT INCHR. JUST ONE.
        sta buf                 ;MAKE IT FIRST CHARACTER.
        ldx #<(buf-1)           ;POINT JUST BEFORE IT.
        ldy #>(buf-1)
        bne datbk
                                ;GO PROCESS.
qdata:  bmi datlop              ;SEARCH FOR ANOTHER DATA STATEMENT.
        lda channl
        bne getnth
        jsr outqst
getnth: jsr qinlin              ;GET ANOTHER LINE.
datbk:  stx txtptr              ;SET FOR "CHRGET".
        sty txtptr+1
datbk1: jsr chrget
        bit valtyp              ;GET VALUE TYPE.
        bpl numins              ;INPUT A NUMBER IF NUMERIC.
        bit inpflg              ;GET?
        bvc setqut              ;NO, GO SET QUOTE.
        inx
        stx txtptr
        lda #0                  ;ZERO TERMINATORS.
        sta charac
        beq resetc
setqut: sta charac              ;ASSUME QUOTED STRING.
        cmp #34                 ;TERMINATORS OK?
        beq nowget              ;YES.
        lda #':'                ;SET TERMINATORS TO ":" AND
        sta charac
        lda #44                 ;COMMA.
resetc: clc
nowget: sta endchr
        lda txtptr
        ldy txtptr+1
        adc #0                  ;C IS SET PROPERLY ABOVE.
        bcc nowge1
        iny
nowge1: jsr strlt2              ;MAKE A STRING DESCRIPTOR FOR THE VALUE
                                ;AND COPY IF NECESSARY.
        jsr st2txt              ;SET TEXT POINTER.
        jsr inpcom              ;DO ASSIGNMENT.
        jmp strdn2
numins: jsr fin
        lda intflg              ;SET CODES ON FLAG.
        jsr qintgr
                                ;GO DECIDE ON FLOAT.
strdn2: jsr chrgot              ;READ LAST CHARACTER.
        beq trmok               ;":" OR EOL IS OK.
        cmp #44                 ;A COMMA?
        beq *+5
        jmp trmnok
trmok:  lda txtptr
        ldy txtptr+1
        sta inpptr              ;SAVE FOR MORE READS.
        sty inpptr+1
        lda vartxt
        ldy vartxt+1
        sta txtptr              ;POINT TO VARIABLE LIST.
        sty txtptr+1
        jsr chrgot              ;LOOK AT LAST VARIABLE LIST CHARACTER.
        beq varend              ;THAT'S THE END OF THE LIST.
        jsr chkcom              ;NOT END. CHECK FOR COMMA.
        jmp inloop
;
; SUBROUTINE TO FIND DATA
; THE SEARCH IS MADE BY USING THE EXECUTION CODE FOR DATA TO
; SKIP OVER STATEMENTS. THE START WORD OF EACH STATEMENT
; IS COMPARED WITH "DATATK". EACH NEW LINE NUMBER
; IS STORED IN "DATLIN" SO THAT IF AN ERROR OCCURS
; WHILE READING DATA THE ERROR MESSAGE CAN GIVE THE LINE
; NUMBER OF THE ILL-FORMATTED DATA.
;
datlop: jsr datan               ;SKIP SOME TEXT.
        iny
        tax                     ;END OF LINE?
        bne nowlin              ;SHO AIN'T.
        ldx #errod              ;YES = "NO DATA" ERROR.
        iny
        lda (txtptr),y
        beq errgo5
        iny
        lda (txtptr),y          ;GET HIGH BYTE OF LINE NUMBER.
        sta datlin
        iny
        lda (txtptr),y          ;GET LOW BYTE.
        iny
        sta datlin+1
nowlin: lda (txtptr),y          ;HOW IS IT?
        tax
        jsr addon               ;ADD [Y] TO [TXTPTR].
        cpx #datatk             ;IS IT A "DATA" STATEMENT.
        bne datlop              ;NOT QUITE RIGHT. KEEP LOOKING.
        jmp datbk1              ;THIS IS THE ONE !
varend: lda inpptr              ;PUT AWAY A NEW DATA PNTR MAYBE.
        ldy inpptr+1
        ldx inpflg
        bpl vary0
        jmp resfin
vary0:  ldy #0
        lda (inpptr),y          ;LAST DATA CHR COULD HAVE BEEN
                                ;COMMA OR COLON BUT SHOULD BE NULL.
        beq inprts              ;IT IS NULL.
        lda channl              ;IF NOT TERMINAL, NO TYPE.
        bne inprts
        lda #<exignt
        ldy #>exignt
        jmp strout              ;TYPE "?EXTRA IGNORED"
inprts: rts                     ;DO NEXT STATEMENT.
        .org $CCFC
exignt: .byte "?EXTRA IGNORED",13
        .byte 0
tryagn: .byte "?REDO FROM START",13
        .byte 0
; ----- The next code is the "next code" -----
;
; A "FOR" ENTRY ON THE STACK HAS THE FOLLOWING FORMAT:
;
; LOW ADDRESS
;	TOKEN (FORTK) 1 BYTE
;	A POINTER TO THE LOOP VARIABLE 2 BYTES
;	THE STEP 4+ADDPRC BYTES
;	A BYTE REFLECTING THE SIGN OF THE INCREMENT 1 BYTE
;	THE UPPER VALUE (PACKED) 4+ADDPRC BYTES
;	THE LINE NUMBER OF THE "FOR" STATEMENT 2 BYTES
;	A TEXT POINTER INTO THE "FOR" STATEMENT 2 BYTES
; HIGH ADDRESS
;
; TOTAL 16+2*ADDPRC BYTES.
;
        .org $CD1E
next:   bne getfor
        ldy #0                  ;WITHOUT ARG CALL "FNDFOR" WITH
        beq stxfor              ;[FORPNT]=0.
getfor: jsr ptrget              ;GET A POINTER TO LOOP VARIABLE
stxfor: sta forpnt              ;INTO "FORPNT".
        sty forpnt+1
        jsr fndfor              ;FIND THE MATCHING ENTRY IF ANY.
        beq havfor
        ldx #errnf              ;"NEXT WITHOUT FOR".
errgo5: beq errgo4
havfor: txs                     ;SETUP STACK. CHOP FIRST.
        txa
        clc
        adc #4                  ;POINT TO INCREMENT
        pha                     ;SAVE THIS POINTER TO RESTORE TO [A]
        adc #5+addprc           ;POINT TO UPPER LIMIT
        sta index2              ;SAVE AS INDEX
        pla                     ;RESTORE POINTER TO INCREMENT
        ldy #1                  ;SET HI ADDR OF THING TO MOVE.
        jsr movfm               ;GET QUANTITY INTO THE FAC.
        tsx
        lda 257+7+addprc,x      ;SET SIGN CORRECTLY.
        sta facsgn
        lda forpnt
        ldy forpnt+1
        jsr fadd                ;ADD INC TO LOOP VARIABLE.
        jsr movvf               ;PACK THE FAC INTO MEMORY.
        ldy #1
        jsr fcompn              ;COMPARE FAC WITH UPPER VALUE.
        tsx
        sec
        sbc 257+7+addprc,x      ;SUBTRACT SIGN OF INC FROM SIGN OF
                                ;OF (CURRENT VALUE-FINAL VALUE).
        beq loopdn              ;IF SIGN (FINAL-CURRENT)-SIGN STEP=0
                                ;THEN LOOP IS DONE.
        lda 2*addprc+12+257,x
        sta curlin              ;STORE LINE NUMBER OF "FOR" STATEMENT.
        lda 257+13+(2*addprc),x
        sta curlin+1
        lda 2*addprc+15+257,x
        sta txtptr              ;STORE TEXT PNTR INTO "FOR" STATEMENT.
        lda 2*addprc+14+257,x
        sta txtptr+1
newsgo: jmp newstt              ;PROCESS NEXT STATEMENT.
loopdn: txa
        adc #2*addprc+15        ;ADDS 16 WITH CARRY.
        tax
        txs                     ;NEW STACK PNTR.
        jsr chrgot
        cmp #44                 ;COMMA AT END?
        bne newsgo
        jsr chrget
        jsr getfor              ;DO NEXT BUT DON'T ALLOW BLANK VARIABLE
                                ;PNTR. [VARPNT] IS THE STK PNTR WHICH
                                ;NEVER MATCHES ANY POINTER.
                                ;JSR TO PUT ON DUMMY NEWSTT ADDR.
; ----- Formula evaluation code -----
;
; THESE ROUTINES CHECK FOR CERTAIN "VALTYP".
; [C] IS NOT PRESERVED.
;
        .org $CD8A
frmnum: jsr frmevl
chknum: clc
        .byte $24
chkstr: sec                     ;SET CARRY.
chkval: bit valtyp              ;WILL NOT F UP "VALTYP".
        bmi docstr
        bcs chkerr
chkok:  rts
docstr: bcs chkok
chkerr: ldx #errtm
errgo4: jmp error
;
; THE FORMULA EVALUATOR STARTS WITH
; [TXTPTR] POINTING TO THE FIRST CHARACTER OF THE FORMULA.
; AT THE END [TXTPTR] POINTS TO THE TERMINATOR.
; THE RESULT IS LEFT IN THE FAC.
; ON RETURN [A] DOES NOT REFLECT THE TERMINATOR.
;
; THE FORMULA EVALUATOR USES THE OPERATOR LIST (OPTAB)
; TO DETERMINE PRECEDENCE AND DISPATCH ADDRESSES FOR 
; EACH OPERATOR.
; A TEMPORARY RESULT ON THE STACK HAS THE FOLLOWING FORMAT.
;	THE ADDRESS OF THE OPERATOR ROUTINE.
;	THE FLOATING POINT TEMPORARY RESULT.
;	THE PRECEDENCE OF THE OPERATOR.
;
        .org $CD9E
frmevl: ldx txtptr
        bne frmev1
        dec txtptr+1
frmev1: dec txtptr
        ldx #0                  ;INITIAL DUMMY PRECEDENCE IS 0.
        .byte $24
lpoper: pha                     ;SAVE LOW PRECEDENCE. (MASK.)
        txa
        pha                     ;SAVE HIGH PRECEDENCE.
        lda #1
        jsr getstk              ;MAKE SURE THERE IS ROOM FOR
                                ;RECURSIVE CALLS.
        jsr eval                ;EVALUATE SOMETHING.
        lda #0                  ;PREPARE TO BUILD MASK MAYBE.
        sta opmask
tstop:  jsr chrgot              ;REGET LAST CHARACTER.
loprel: sec                     ;PREP TO SUBTRACT.
        sbc #greatk             ;IS CURRENT CHARACTER A RELATION?
        bcc endrel              ;NO. RELATIONS ALL THROUGH.
        cmp #lesstk-greatk+1    ;REALLY RELATIONAL?
        bcs endrel              ;NO -- JUST BIG.
        cmp #1                  ;RESET CARRY FOR ZERO ONLY.
        rol a                   ;0 TO 1, 1 TO 2, 2 TO 4.
        eor #1
        eor opmask              ;BRING IN THE OLD BITS.
        cmp opmask              ;MAKE SURE THE NEW MASK IS BIGGER.
        bcc snerr5              ;SYNTAX ERROR. BECAUSE TWO OF THE SAME.
        sta opmask              ;SAVE MASK.
        jsr chrget
        jmp loprel              ;GET THE NEXT CANDIDATE.
endrel: ldx opmask              ;WERE THERE ANY?
        bne finrel              ;YES, HANDLE AS SPECIAL OP.
        bcs qop                 ;NOT AN OPERATOR.
        adc #greatk-plustk
        bcc qop                 ;NOT AN OPERATOR.
        adc valtyp              ;[C]=1.
        bne *+5                 ;ONLY IF [A]=0 AND [VALTYP]=-1 (A STR).
        jmp cat
        adc #$FF                ;GET BACK ORIGINAL [A].
        sta index1
        asl a                   ;MULTIPLY BY 2.
        adc index1              ;BY THREE.
        tay                     ;SET UP FOR LATER.
qprec:  pla                     ;GET PREVIOUS PRECEDENCE.
        cmp optab,y             ;IS OLD PRECEDENCE GREATER OR EQUAL?
        bcs qchnum              ;YES, GO OPERATE.
        jsr chknum              ;CAN'T BE STRING HERE.
doprec: pha                     ;SAVE OLD PRECEDENCE.
negprc: jsr dopre1              ;SET A RETURN ADDRESS FOR OP.
        pla                     ;PULL OFF PREVIOUS PRECEDENCE.
        ldy opptr               ;GET POINTER TO OP.
        bpl qprec1              ;THAT'S A REAL OPERATOR.
        tax                     ;DONE ?
        beq qopgo               ;DONE !
        bne pulstk
finrel: lsr valtyp              ;GET VALUE TYPE INTO "C".
        txa
        rol a                   ;PUT VALTYP INTO LOW ORDER BIT OF MASK.
        ldx txtptr              ;DECREMENT TEXT POINTER.
        bne finre2
        dec txtptr+1
finre2: dec txtptr
        ldy #ptdorl-optab       ;MAKE [YREG] POINT AT OPERATOR ENTRY.
        sta opmask              ;SAVE THE OPERATION MASK.
        bne qprec               ;SAVE IT ALL. BR ALWAYS.
                                ;NOTE B7(VALTYP)=0 SO CHKNUM CALL IS OK.
qprec1: cmp optab,y             ;LAST PRECEDENCE IS GREATER?
        bcs pulstk              ;YES, GO OPERATE.
        bcc doprec              ;NO SAVE ARGUMENT AND GET OTHER OPERAND.
dopre1: lda optab+2,y
        pha                     ;DISP ADDR GOES ONTO STACK.
        lda optab+1,y
        pha
        jsr pushf1              ;SAVE FAC ON STACK UNPACKED.
        lda opmask              ;[ACCA] MAY BE MASK FOR REL.
        jmp lpoper
snerr5: jmp snerr               ;GO TO AN ERROR.
pushf1: lda facsgn
        ldx optab,y             ;GET HIGH PRECEDENCE.
pushf:  tay                     ;GET POINTER INTO STACK.
        pla
        sta index1
        inc index1
        pla
        sta index1+1
        tya
                                ;STORE FAC ON STACK UNPACKED.
        pha                     ;START WITH SIGN SET UP.
forpsh: jsr round               ;PUT ROUNDED FAC ON STACK.
        lda faclo               ;ENTRY POINT TO SKIP STORING SIGN.
        pha
        lda facmo
        pha
        lda facmoh
        pha
        lda facho
        pha
        lda facexp
        pha
        jmp (index1)            ;RETURN.
qop:    ldy #255
        pla                     ;GET HIGH PRECEDENCE OF LAST OP.
qopgo:  beq qoprts              ;DONE !
qchnum: cmp #100                ;RELATIONAL OPERATOR?
        beq unpstk              ;YES, DON'T CHECK OPERAND.
        jsr chknum              ;MUST BE NUMBER.
unpstk: sty opptr               ;SAVE OPERATOR'S POINTER FOR NEXT TIME.
pulstk: pla                     ;GET MASK FOR REL OP IF IT IS ONE.
        lsr a                   ;SETUP [C] FOR DOREL'S "CHKVAL".
        sta domask              ;SAVE FOR "DOCMP".
        pla                     ;UNPACK STACK INTO ARG.
        sta argexp
        pla
        sta argho
        pla
        sta argmoh
        pla
        sta argmo
        pla
        sta arglo
        pla
        sta argsgn
        eor facsgn              ;GET PROBABLE RESULT SIGN.
        sta arisgn              ;ARITHMETIC SIGN. USED BY
                                ;ADD, SUB, MULT, DIV.
qoprts: lda facexp              ;GET IT AND SET CODES.
unprts: rts                     ;RETURN.
        .org $CE83
eval:   jmp (ieval)
eval9:  lda #0                  ;ASSUME VALUE WILL BE NUMERIC.
        sta valtyp
eval0:  jsr chrget              ;GET A CHARACTER.
        bcs eval2
eval1:  jmp fin                 ;IT IS A NUMBER.
eval2:  jsr isletc              ;VARIABLE NAME?
        bcc *+5                 ;YES.
        jmp isvar
        cmp #pi
        bne qdot
        lda #<pival
        ldy #>pival
        jsr movfm               ;PUT VALUE IN FOR PI.
        jmp chrget
        .org $CEA8
pival:  .byte $82
        .byte $49
        .byte $0F
        .byte $DA
        .byte $A1
qdot:   cmp #'.'                ;LEADING CHARACTER OF CONSTANT?
        beq eval1
        cmp #minutk             ;NEGATION?
        beq domin               ;SHO IS.
        cmp #plustk
        beq eval0
        cmp #34                 ;A QUOTE? A STRING?
        bne eval3
strtxt: lda txtptr
        ldy txtptr+1
        adc #0                  ;TO INC, ADD C=1.
        bcc strtx2
        iny
strtx2: jsr strlit              ;YES. GO PROCESS IT.
        jmp st2txt
eval3:  cmp #nottk              ;CHECK FOR "NOT" OPERATOR.
        bne eval4
        ldy #nottab-optab       ;"NOT" HAS PRECEDENCE 90.
        bne gonprc              ;GO DO ITS EVALUATION.
notop:  jsr ayint               ;INTEGERIZE.
        lda faclo               ;GET THE ARGUMENT.
        eor #255
        tay
        lda facmo
        eor #255
        jmp givayf              ;FLOAT [Y,A] AS RESULT IN FAC.
                                ;AND RETURN.
eval4:  cmp #fntk               ;USER-DEFINED FUNCTION?
        bne *+5
        jmp fndoer
        cmp #onefun             ;A FUNCTION NAME?
        bcc parchk              ;FUNCTIONS ARE THE HIGHEST NUMBERED
        jmp isfun               ;CHARACTERS SO NO NEED TO CHECK
                                ;AN UPPER-BOUND.
        .org $CEF1
parchk: jsr chkopn              ;ONLY POSSIBILITY LEFT IS
        jsr frmevl              ;A FORMULA IN PARENTHESIS.
                                ;RECURSIVELY EVALUATE THE FORMULA.
chkcls: lda #41                 ;CHECK FOR A RIGHT PARENTHESE
        .byte $2C
chkopn: lda #40
        .byte $2C
chkcom: lda #44
;
; "SYNCHK" LOOKS AT THE CURRENT CHARACTER TO MAKE SURE IT
; IS THE SPECIFIC THING LOADED INTO ACCA JUST BEFORE THE CALL TO
; "SYNCHK". IF NOT, IT CALLS THE "SYNTAX ERROR" ROUTINE.
; OTHERWISE IT GOBBLES THE NEXT CHAR AND RETURNS,
;
; [A]=NEW CHAR AND TXTPTR IS ADVANCED BY "CHRGET".
;
synchr: ldy #0
        cmp (txtptr),y          ;CHARACTERS EQUAL?
        bne snerr
chrgo5: jmp chrget
snerr:  ldx #errsn              ;"SYNTAX ERROR"
        jmp error
domin:  ldy #negtab-optab       ;A PRECEDENCE BELOW "^".
gonprc: pla                     ;GET RID OF RTS ADDR.
        pla
        jmp negprc              ;EVALUTE FOR NEGATION.
stop1:  jsr stopkey
        bne stop2
        sec                     ;Z and C: it’s down
        rts
stop2:  clc
        rts

; Which column the cursor’s in.
column: sec
        jsr plot
        tya
        rts
        .org $CF28
isvar:  jsr ptrget              ;GET A PNTR TO VARIABLE.
isvret: sta facmo
        sty facmo+1
        lda varnam
        ldy varnam+1
                                ;CHECK TIME,TIME$,STATUS.
        ldx valtyp
        beq gooo                ;THE STRING IS SET UP.
        ldx #0
        stx facov
        bit faclo               ;AN ARRAY?
        bpl strrts              ;YES.
        cmp #'T'                ;TI$?
        bne strrts
        cpy #'I'+128
        bne strrts
        jsr gettim              ;YES. PUT TIME IN FACMOH-LO.
        sty tenexp              ;Y=0.
        dey
        sty fbufpt
        ldy #6                  ;SIX	DIGITS TO PRINT.
        sty deccnt
        ldy #fdcend-foutbl
        jsr foutim              ;CONVERT TO ASCII.
        jmp timstr
strrts: rts
gooo:
        ldx intflg
        bpl gooooo
        ldy #0
        lda (facmo),y           ;FETCH HIGH.
        tax
        iny
        lda (facmo),y
        tay                     ;PUT LOW IN Y.
        txa                     ;GET HIGH IN A.
        jmp givayf
                                ;FLOAT AND RETURN.
gooooo:
        bit faclo               ;AN ARRAY?
        bpl gomovf              ;YES.
        cmp #'T'
        bne qstatv
        cpy #'I'
        bne gomovf
        jsr gettim
        tya                     ;FOR FLOATB.
        ldx #160                ;SET EXPONNENT.
        jmp floatb
gettim: jsr rdtim
        stx facmo
        sty facmoh
        sta faclo
        ldy #0
        sty facho               ;ZERO HIGHEST.
        rts
qstatv:
        cmp #'S'
        bne gomovf
        cpy #'T'
        bne gomovf
        lda cqstat
        jmp float
gomovf:
        lda facmo
        ldy facmo+1
        jmp movfm               ;MOVE ACTUAL VALUE IN.
                                ;AND RETURN.
        .org $CFA7
isfun:  asl a                   ;MULTIPLY BY TWO.
        pha
        tax
        jsr chrget              ;SET UP FOR SYNCHK.
        cpx #2*lasnum-256+1     ;IS IT PAST "LASNUM"?
        bcc oknorm              ;NO, MUST BE NORMAL FUNCTION.
;
; MOST FUNCTIONS TAKE A SINGLE ARGUMENT.
; THE RETURN ADDRESS OF THESE FUNCTIONS IS "CHKNUM"
; WHICH ASCERTAINS THAT [VALTYP]=0  (NUMERIC).
; NORMAL FUNCTIONS THAT RETURN STRING RESULTS
; (E.G., CHR$) MUST POP OFF THAT RETURN ADDR AND
; RETURN DIRECTLY TO "FRMEVL".
;
; THE SO-CALLED "FUNNY" FUNCTIONS CAN TAKE MORE THAN ONE ARGUMENT,
; THE FIRST OF WHICH MUST BE STRING AND THE SECOND OF WHICH
; MUST BE A NUMBER BETWEEN 0 AND 255.
; THE CLOSED PARENTHESIS MUST BE CHECKED AND RETURN IS DIRECTLY
; TO "FRMEVL" WITH THE TEXT PNTR POINTING BEYOND THE ")".
; THE POINTER TO THE DESCRIPTOR OF THE STRING ARGUMENT
; IS STORED ON THE STACK UNDERNEATH THE VALUE OF THE
; INTEGER ARGUMENT.
;
        jsr chkopn              ;CHECK FOR AN OPEN PARENTHESE
        jsr frmevl              ;EAT OPEN PAREN AND FIRST ARG.
        jsr chkcom              ;TWO ARGS SO COMMA MUST DELIMIT.
        jsr chkstr              ;MAKE SURE FIRST WAS STRING.
        pla                     ;GET FUNCTION NUMBER.
        tax
        lda facmo+1             ;SAVE POINTER AT STRING DESCRIPTOR
        pha
        lda facmo
        pha
        txa
        pha                     ;RESAVE FUNCTION NUMBER.
                                ;THIS MUST BE ON STACK SINCE RECURSIVE.
        jsr getbyt              ;[X]=VALUE OF FORMULA.
        pla                     ;GET FUNCTION NUMBER.
        tay
        txa
        pha
        jmp fingo               ;DISPATCH TO FUNCTION.
oknorm: jsr parchk              ;READ A FORMULA SURROUNDED BY PARENS.
        pla                     ;GET DISPATCH FUNCTION.
        tay
fingo:  lda fundsp-2*onefun+256,y;MODIFY DISPATCH ADDRESS.
        sta jmper+1
        lda fundsp-2*onefun+257,y
        sta jmper+2
        jsr jmper               ;DISPATCH!
                                ;STRING FUNCTIONS REMOVE THIS RET ADDR.
        jmp chknum              ;CHECK IT FOR NUMERICNESS AND RETURN.
        .org $CFE6
orop:   ldy #255                ;MUST ALWAYS COMPLEMENT..
        .byte $2C
andop:  ldy #0
        sty count               ;OPERATOR.
        jsr ayint               ;[FACMO&LO]=INT VALUE AND CHECK SIZE.
        lda facmo               ;USE DEMORGAN'S LAW ON HIGH
        eor count
        sta integr
        lda faclo               ;AND LOW.
        eor count
        sta integr+1
        jsr movfa
        jsr ayint               ;[FACMO&LO]=INT OF ARG.
        lda faclo
        eor count
        and integr+1
        eor count               ;FINISH OUT DEMORGAN.
        tay                     ;SAVE HIGH.
        lda facmo
        eor count
        and integr
        eor count
        jmp givayf              ;FLOAT [A.Y] AND RET TO USER.
;
; TIME TO PERFORM A RELATIONAL OPERATOR.
; [DOMASK] CONTAINS THE BITS AS TO WHICH RELATIONAL
; OPERATOR IT WAS. CARRY BIT ON=STRING COMPARE.
;
        .org $D016
dorel:  jsr chkval              ;CHECK FOR MATCH.
        bcs strcmp              ;IT IS A STRING.
        lda argsgn              ;PACK ARG FOR FCOMP.
        ora #127
        and argho
        sta argho
        lda #<argexp
        ldy #>argexp
        jsr fcomp
        tax
        jmp qcomp
strcmp: lda #0                  ;RESULT WILL BE NUMERIC.
        sta valtyp
        dec opmask              ;TURN OFF VALTYP WHICH WAS STRING.
        jsr frefac              ;FREE THE FACLO STRING.
        sta dsctmp              ;SAVE FOR LATER.
        stx dsctmp+1
        sty dsctmp+2
        lda argmo               ;GET POINTER TO OTHER STRING.
        ldy argmo+1
        jsr fretmp              ;FREES FIRST DESC POINTER.
        stx argmo
        sty argmo+1
        tax                     ;COPY COUNT INTO X.
        sec
        sbc dsctmp              ;WHICH IS GREATER. IF 0, ALL SET UP.
        beq stasgn              ;JUST PUT SIGN OF DIFFERENCE AWAY.
        lda #1
        bcc stasgn              ;SIGN IS POSITIVE.
        ldx dsctmp              ;LENGTH OF FAC IS SHORTER.
        lda #$FF                ;GET A MINUS 1 FOR NEGATIVES.
stasgn: sta facsgn              ;KEEP FOR LATER.
        ldy #255                ;SET POINTER TO FIRST STRING. (ARG.)
        inx                     ;TO LOOP PROPERLY.
nxtcmp: iny
        dex                     ;ANY CHARACTERS LEFT TO COMPARE?
        bne getcmp              ;NOT DONE YET.
        ldx facsgn              ;USE SIGN OF LENGTH DIFFERENCE
                                ;SINCE ALL CHARACTERS ARE THE SAME.
qcomp:  bmi docmp               ;C IS ALWAYS SET THEN.
        clc
        bcc docmp               ;ALWAYS BRANCH.
getcmp: lda (argmo),y           ;GET NEXT CHAR TO COMPARE.
        cmp (dsctmp+1),y        ;SAME?
        beq nxtcmp              ;YEP. TRY FURTHER.
        ldx #$FF                ;SET A POSITIVE DIFFERENCE.
        bcs docmp               ;PUT STACK BACK TOGETHER.
        ldx #1                  ;SET A NEGATIVE DIFFERENCE.
docmp:  inx                     ;-1 TO 1, 0 TO 2, 1 TO 4.
        txa
        rol a
        and domask
        beq goflot
        lda #$FF                ;MAP 0 TO 0. ALL OTHERS TO -1.
goflot: jmp float               ;FLOAT THE ONE-BYTE RESULT INTO FAC.
; ----- Dimension and variable searching -----
;
; THE "DIM" CODE SETS [DIMFLG] AND THEN FALLS INTO THE VARIABLE SEARCH
; ROUTINE, WHICH LOOKS AT DIMFLG AT THREE DIFFERENT POINTS.
;	1) IF AN ENTRY IS FOUND, "DIMFLG" BEING ON INDICATES
;		A "DOUBLY" DIMENSIONED VARIABLE.
;	2) WHEN A NEW ENTRY IS BEING BUILT "DIMFLG" BEING ON
;		INDICTAES THE INDICES SHOULD BE USED FOR THE
;		SIZE OF EACH INDEX. OTHERWISE THE DEFAULT OF TEN
;		IS USED.
;	3) WHEN THE BUILD ENTRY CODE FINISHES, ONLY IF "DIMFLG" IS OFF
;		WILL INDEXING BE DONE.
;
dim3:   jsr chkcom              ;MUST BE A COMMA
        .org $D081
dim:    tax                     ;SET [ACCX] NONZERO.
;[ACCA] MUST BE NONZERO TO WORK RIGHT.
dim1:   jsr ptrgt1
dimcon: jsr chrgot              ;GET LAST CHARACTER.
        bne dim3
        rts
;
; ROUTINE TO READ THE VARIABLE NAME AT THE CURRENT TEXT POSITION
; AND  PUT A POINTER TO ITS VALUE IN VARPNT. [TXTPTR]
; POINTS TO THE TERMINATING CHARCTER.. NOT THAT EVALUATING SUBSCRIPTS
; IN A VARIABLE NAME CAN CAUSE RECURSIVE CALLS TO "PTRGET" SO AT
; THAT POINT ALL VALUES MUST BE STORED ON THE STACK.
;
        .org $D08B
ptrget: ldx #0                  ;MAKE [ACCX]=0.
        jsr chrgot              ;RETRIEVE LAST CHARACTER.
ptrgt1: stx dimflg              ;STORE FLAG AWAY.
ptrgt2: sta varnam
        jsr chrgot              ;GET CURRENT CHARACTER
                                ;MAYBE WITH FUNCTION BIT OFF.
        jsr isletc              ;CHECK FOR LETTER.
        bcs ptrgt3              ;MUST HAVE A LETTER.
interr: jmp snerr
ptrgt3: ldx #0                  ;ASSUME NO SECOND CHARACTER.
        stx valtyp              ;DEFAULT IS NUMERIC.
        stx intflg
                                ;ASSUME FLOATING.
        jsr chrget              ;GET FOLLOWING CHARACTER.
        bcc issec               ;CARRY RESET BY CHRGET IF NUMERIC.
        jsr isletc              ;SET CARRY IF NOT ALPHABETIC.
        bcc nosec               ;ALLOW ALPHABETICS.
issec:  tax                     ;IT IS A NUMBER -- SAVE IN ACCX.
eatem:  jsr chrget              ;LOOK AT NEXT CHARACTER.
        bcc eatem               ;SKIP NUMERICS.
        jsr isletc
        bcs eatem               ;SKIP ALPHABETICS.
nosec:  cmp #'$'                ;IS IT A STRING?
        bne notstr              ;IF NOT, [VALTYP]=0.
        lda #$FF                ;SET [VALTYP]=255 (STRING !).
        sta valtyp
        bne turnon              ;ALWAYS GOES.
notstr: cmp #'%'                ;INTEGER VARIABLE?
        bne strnam              ;NO.
        lda subflg
        bne interr
        lda #128
        sta intflg              ;SET FLAG.
        ora varnam              ;TURN ON BOTH HIGH BITS.
        sta varnam
turnon: txa
        ora #128                ;TURN ON MSB OF SECOND CHARACTER.
        tax
        jsr chrget              ;GET CHARACTER AFTER $.
strnam: stx varnam+1            ;STORE AWAY SECOND CHARACTER.
        sec
        ora subflg              ;ADD FLAG WHETHER TO ALLOW ARRAYS.
        sbc #40                 ;(CHECK FOR "(") WON'T MATCH IF SUBFLG SET.
        bne *+5                 ;IT IS!
        jmp isary
        ldy #0                  ;ALLOW SUBSCRIPTS AGAIN.
        sty subflg
        lda vartab              ;PLACE TO START SEARCH.
        ldx vartab+1
stxfnd: stx lowtr+1
lopfnd: sta lowtr
        cpx arytab+1            ;AT END OF TABLE YET?
        bne lopfn
        cmp arytab
        beq notfns              ;YES. WE COULDN'T FIND IT.
lopfn:  lda varnam
        cmp (lowtr),y           ;COMPARE HIGH ORDERS.
        bne notit               ;NO COMPARISON.
        lda varnam+1
        iny
        cmp (lowtr),y           ;AND THE LOW PART?
        beq finptr              ;THAT'S IT ! THAT'S IT !
        dey
notit:  clc
        lda lowtr
        adc #6+addprc           ;MAKES NO DIF AMONG TYPES.
        bcc lopfnd
        inx
        bne stxfnd              ;ALWAYS BRANCHES.
;
; TEST FOR A LETTER.	/ CARRY OFF= NOT A LETTER.
;			  CARRY ON= A LETTER.
;
        .org $D113
isletc: cmp #'A'
        bcc islrts              ;IF LESS THAN "A", RET.
        sbc #'Z'+1
        sec
        sbc #256-'Z'-1          ;RESET CARRY IF [A] .GT. "Z".
islrts: rts                     ;RETURN TO CALLER.
        .org $D11D
notfns: pla                     ;CHECK WHO'S CALLING.
        pha                     ;RESTORE IT.
        cmp #<(isvret-1)        ;IS EVAL CALLING?
        bne notevl              ;NO, CARRY ON.
ldzr:   lda #<zero              ;SET UP PNTR TO SIMULATED ZERO.
        ldy #>zero
        rts                     ;FOR STRINGS OR NUMERIC.
                                ;AND FOR INTEGERS TOO.
notevl:
        lda varnam
        ldy varnam+1
        cmp #'T'
        bne qstavr
        cpy #'I'+128
        beq ldzr
        cpy #'I'
        bne qstavr
gobadv: jmp snerr
qstavr:
        cmp #'S'
        bne varok
        cpy #'T'
        beq gobadv
varok:  lda arytab
        ldy arytab+1
        sta lowtr               ;LOWEST THING TO MOVE.
        sty lowtr+1
        lda strend              ;GET HIGHEST ADDR TO MOVE.
        ldy strend+1
        sta hightr
        sty hightr+1
        clc
        adc #6+addprc
        bcc noteve
        iny
noteve: sta highds              ;PLACE TO STUFF IT.
        sty highds+1
        jsr bltu                ;MOVE IT ALL.
                                ;NOTE [Y,A] HAS [HIGHDS] FOR REASON.
        lda highds              ;AND SET UP
        ldy highds+1
        iny
        sta arytab              ;NEW START OF ARRAY TABLE.
        sty arytab+1
        ldy #0                  ;GET ADDR OF VARIABLE ENTRY.
        lda varnam
        sta (lowtr),y
        iny
        lda varnam+1
        sta (lowtr),y           ;STORE NAME OF VARIABLE.
        lda #0
        iny
        sta (lowtr),y
        iny
        sta (lowtr),y
        iny
        sta (lowtr),y
        iny
        sta (lowtr),y           ;FOURTH ZERO FOR DEF FUNC.
        iny
        sta (lowtr),y
finptr: lda lowtr
        clc
        adc #2
        ldy lowtr+1
        bcc finnow
        iny
finnow: sta varpnt              ;THIS IS IT.
        sty varpnt+1
        rts
; ----- Multiple dimension code -----
        .org $D194
fmaptr: lda count
        asl a
        adc #5                  ;POINT TO ENTRIES. C CLR'D BY ASL.
        adc lowtr
        ldy lowtr+1
        bcc jsrgm
        iny
jsrgm:  sta arypnt
        sty arypnt+1
        rts
        .org $D1A5
n32768: .byte 144,128,0,0       ;-32768.
;
; INTIDX READS A FORMULA FROM THE CURRENT POSITION AND
; TURNS IT INTO A POSITIVE INTEGER
; LEAVING THE RESULT IN FACMO&LO. NEGATIVE ARGUMENTS
; ARE NOT ALLOWED.
;
        .org $D1B2
intidx: jsr chrget
        jsr frmevl              ;GET A NUMBER
posint: jsr chknum
        lda facsgn
        bmi nonono              ;IF NEGATIVE, BLOW HIM OUT.
ayint:  lda facexp
        cmp #144                ;FAC .GT. 32767?
        bcc qintgo
        lda #<n32768            ;GET ADDR OF -32768.
        ldy #>n32768
        jsr fcomp               ;SEE IF FAC=[[Y,A]].
nonono: bne fcerr               ;NO, FAC IS TOO BIG.
qintgo: jmp qint                ;GO TO QINT AND SHOVE IT.
;
; FORMAT OF ARRAYS IN CORE.
;
; DESCRIPTOR:
;	LOWBYTE = FIRST CHARACTER.
;	HIGHBYTE = SECOND CHARACTER (200 BIT IS STRING FLAG).
; LENGTH OF ARRAY IN CORE IN BYTES (INCLUDES EVERYTHING).
; NUMBER OF DIMENSIONS.
; FOR EACH DIMENSION STARTING WITH THE FIRST A LIST
; (2 BYTES EACH) OF THE MAX INDICE+1
; THE VALUES
;
        .org $D1D1
isary:  lda dimflg
        ora intflg
        pha                     ;SAVE [DIMFLG] FOR RECURSION.
        lda valtyp
        pha                     ;SAVE [VALTYP] FOR RECURSION.
        ldy #0                  ;SET NUMBER OF DIMENSIONS TO ZERO.
indlop: tya                     ;SAVE NUMBER OF DIMS.
        pha
        lda varnam+1            ;SAVE LOOKS.
        pha
        lda varnam
        pha
        jsr intidx              ;EVALUATE INDICE INTO FACMO&LO.
        pla                     ;GET BACK ALL... WE'RE HOME.
        sta varnam
        pla
        sta varnam+1
        pla                     ;(# OF DIMS).
        tay
        tsx
        lda 258,x
        pha                     ;PUSH DIMFLG AND VALTYP FURTHER.
        lda 257,x
        pha
        lda indice              ;PUT INDICE ONTO STACK.
        sta 258,x               ;UNDER DIMFLG AND VALTYP.
        lda indice+1
        sta 257,x
        iny                     ;INCREMENT # OF DIMS.
        jsr chrgot              ;GET TERMINATING CHARACTER.
        cmp #44                 ;A COMMA?
        beq indlop              ;YES.
        sty count               ;SAVE COUNT OF DIMS.
        jsr chkcls              ;MUST BE CLOSED PAREN.
        pla
        sta valtyp              ;GET VALTYP AND
        pla
        sta intflg
        and #127
        sta dimflg              ;DIMFLG OFF STACK.
        ldx arytab              ;PLACE TO START SEARCH.
        lda arytab+1
lopfda: stx lowtr
        sta lowtr+1
        cmp strend+1            ;END OF ARRAYS?
        bne lopfdv
        cpx strend
        beq notfdd              ;A FINE THING! NO ARRAY!.
lopfdv: ldy #0
        lda (lowtr),y
        iny
        cmp varnam              ;COMPARE HIGH ORDERS.
        bne nmary1              ;NO WAY IS IT THIS. GET OUT OF HERE.
        lda varnam+1
        cmp (lowtr),y           ;LOW ORDERS?
        beq gotary              ;WELL, HERE IT IS !!
nmary1: iny
        lda (lowtr),y           ;GET LENGTH.
        clc
        adc lowtr
        tax
        iny
        lda (lowtr),y
        adc lowtr+1
        bcc lopfda              ;ALWAYS BRANCHES.
        .org $D245
bserr:  ldx #errbs              ;GET BAD SUB ERROR NUMBER.
        .byte $2C
fcerr:  ldx #errfc              ;TOO BIG. "FUNCTION CALL" ERROR.
errgo3: jmp error
gotary: ldx #errdd              ;PERHAPS A "RE-DIMENSION" ERROR
        lda dimflg              ;TEST THE DIMFLG
        bne errgo3
        jsr fmaptr
        lda count               ;GET NUMBER OF DIMS INPUT.
        ldy #4
        cmp (lowtr),y           ;# OF DIMS THE SAME?
        bne bserr               ;SAME SO GO GET DEFINITION.
        jmp getdef
;
; HERE WHEN VARIABLE IS NOT FOUND IN THE ARRAY TABLE.
;
; BUILDING AN ENTRY.
;
;	PUT DOWN THE DESCRIPTOR.
;	SETUP NUMBER OF DIMENSIONS.
;	MAKE SURE THERE IS ROOM FOR THE NEW ENTRY.
;	REMEMBER "VARPNT".
;	TALLY=4.
;	SKIP 2 LOCS FOR LATER FILL IN OF SIZE.
; LOOP: GET AN INDICE
;	PUT DOWN NUMBER+1 AND INCREMENT VARPTR.
;	TALLY=TALLY*NUMBER+1.
;	DECREMENT NUMBER-DIMS.
;	BNE LOOP
;	CALL "REASON" WITH [Y,A] REFLECTING LAST LOC OF VARIABLE.
;	UPDATE STREND.
;	ZERO ALL.
;	MAKE TALLY INCLUDE MAXDIMS AND DESCRIPTOR.
;	PUT DOWN TALLY.
;	IF CALLED BY DIMENSION, RETURN.
;	OTHERWISE INDEX INTO THE VARIABLE AS IF IT
;	 WERE FOUND ON THE INITIAL SEARCH.
;
notfdd: jsr fmaptr              ;FORM ARYPNT.
        jsr reason
        lda #0
        tay
        sta curtol+1
        ldx #5
        lda varnam              ;THIS CODE ONLY WORKS FOR INTPRC=1
        sta (lowtr),y           ;IF ADDPRC=1.
        bpl notflt
        dex
notflt: iny
        lda varnam+1
        sta (lowtr),y
        bpl stomlt
        dex
        dex
stomlt: stx curtol
        lda count
        iny
        iny
        iny
        sta (lowtr),y           ;SAVE NUMBER OF DIMENSIONS.
loppta: ldx #11                 ;DEFAULT SIZE.
        lda #0
        bit dimflg
        bvc notdim              ;NOT IN A DIM STATEMENT.
        pla                     ;GET LOW ORDER OF INDICE.
        clc
        adc #1
        tax
        pla                     ;GET HIGH PART OF INDICE.
        adc #0
notdim: iny
        sta (lowtr),y           ;STORE HIGH PART OF INDICE.
        iny
        txa
        sta (lowtr),y           ;STORE LOW ORDER OF INDICE.
        jsr umult               ;[X,A]=[CURTOL]*[LOWTR,Y]
        stx curtol              ;SAVE NEW TALLY.
        sta curtol+1
        ldy index
        dec count               ;ANY MORE INDICES LEFT?
        bne loppta              ;YES.
        adc arypnt+1
        bcs omerr1              ;OVERFLOW.
        sta arypnt+1            ;COMPUTE WHERE TO ZERO.
        tay
        txa
        adc arypnt
        bcc grease
        iny
        beq omerr1
grease: jsr reason              ;GET ROOM.
        sta strend              ;NEW END OF STORAGE.
        sty strend+1
        lda #0                  ;STORING [ACCA] IS FASTER THAN CLEAR.
        inc curtol+1
        ldy curtol
        beq deccur
zerita: dey
        sta (arypnt),y
        bne zerita              ;NO. CONTINUE.
deccur: dec arypnt+1
        dec curtol+1
        bne zerita              ;DO ANOTHER BLOCK.
        inc arypnt+1            ;BUMP BACK UP. WILL USE LATER.
        sec
        lda strend              ;RESTORE [ACCA].
        sbc lowtr               ;DETERMINE LENGTH.
        ldy #2
        sta (lowtr),y           ;LOW.
        lda strend+1
        iny
        sbc lowtr+1
        sta (lowtr),y           ;HIGH.
        lda dimflg
        bne dimrts              ;BYE.
        iny
;
; AT THIS POINT [LOWTR,Y] POINTS BEYOND THE SIZE TO THE NUMBER OF
; DIMENSIONS. STRATEGY:
;	NUMDIM=NUMBER OF DIMENSIONS.
;	CURTOL=0.
; INLPNM:GET A NEW INDICE.
;	MAKE SURE INDICE IS NOT TOO BIG.
;	MULTIPLY CURTOL BY CURMAX.
;	ADD INDICE TO CURTOL.
;	NUMDIM=NUMDIM-1.
;	BNE	INLPNM.
;	USE [CURTOL]*4 AS OFFSET.
;
getdef: lda (lowtr),y
        sta count               ;SAVE A COUNTER.
        lda #0                  ;ZERO [CURTOL].
        sta curtol
inlpnm: sta curtol+1
        iny
        pla                     ;GET LOW INDICE.
        tax
        sta indice
        pla                     ;AND THE HIGH PART
        sta indice+1
        cmp (lowtr),y           ;COMPARE WITH MAX INDICE.
        bcc inlpn2
        bne bserr7              ;IF GREATER, "BAD SUBSCRIPT" ERROR.
        iny
        txa
        cmp (lowtr),y
        bcc inlpn1
bserr7: jmp bserr
omerr1: jmp omerr
inlpn2: iny
inlpn1: lda curtol+1            ;DON'T MULTIPLY IF CURTOL=0.
        ora curtol
        clc                     ;PREPARE TO GET INDICE BACK.
        beq addind              ;GET HIGH PART OF INDICE BACK.
        jsr umult               ;MULTIPLY [CURTOL] BY [LOWTR,Y,Y+1].
        txa
        adc indice              ;ADD IN [INDICE].
        tax
        tya
        ldy index1
addind: adc indice+1
        stx curtol
        dec count               ;ANY MORE?
        bne inlpnm              ;YES.
        sta curtol+1            ;FIX ARRAY BUG ****
        ldx #5                  ;THIS CODE ONLY WORKS FOR INTPRC=1
        lda varnam              ;IF ADDPRC=1.
        bpl notfl1
        dex
notfl1: lda varnam+1
        bpl stoml1
        dex
        dex
stoml1: stx addend
        lda #0
        jsr umultd              ;ON RTS, A&Y=HI . X=LO.
        txa
        adc arypnt
        sta varpnt
        tya
        adc arypnt+1
        sta varpnt+1
        tay
        lda varpnt
dimrts: rts                     ;RETURN TO CALLER.
; ----- Integer arithmetic routines -----
                                ;TWO BYTE UNSIGNED INTEGER MULTIPLY.
                                ;THIS IS FOR MULTIPLY DIMENSIONED ARRAYS.
; [X,Y]=[X,A]=[CURTOL]*[LOWTR,Y,Y+1].
umult:  sty index
        lda (lowtr),y
        sta addend              ;LOW, THEN HIGH.
        dey
        lda (lowtr),y           ;PUT [LOWTR,Y,Y+1] IN FASTER MEMORY.
umultd: sta addend+1
        lda #16
        sta deccnt
        ldx #0                  ;CLR THE ACCS.
        ldy #0                  ;RESULT INITIALLY ZERO.
umultc: txa
        asl a                   ;MULTIPLY BY TWO.
        tax
        tya
        rol a
        tay
        bcs omerr1              ;TWO MUCH !
        asl curtol
        rol curtol+1
        bcc umlcnt              ;NOTHING IN THIS POSITION TO MULTIPLY.
        clc
        txa
        adc addend
        tax
        tya
        adc addend+1
        tay
        bcs omerr1              ;MAN, JUST TOO MUCH !
umlcnt: dec deccnt              ;DONE?
        bne umultc              ;KEEP IT UP.
umlrts: rts                     ;YES, ALL DONE.
; ----- Fre function and integer to floating routines -----
        .org $D391
givayf: ldx #0
        stx valtyp
        sta facho
        sty facho+1
        ldx #144                ;SET EXPONENT TO 2^16.
        jmp floats              ;TURN IT TO A FLOATING PNT #.
        .org $D39E
pos:    jsr column              ;GET POSITION, in Y too
        .org $D3A2
sngflt: lda #0
        beq givayf              ;FLOAT IT.
; ----- Simple-user-defined-function code -----
;
; NOTE ONLY SINGLE ARGUMENTS ARE ALLOWED TO FUNCTIONS
; AND FUNCTIONS MUST BE OF THE SINGLE LINE FORM:
;	DEF FNA(X)=X^2+X-2
; NO STRINGS CAN BE INVOLVED WITH THESE FUNCTIONS.
;
; IDEA: CREATE A SIMPLE VARIABLE ENTRY
; WHOSE FIRST CHARACTER HAS THE 200 BIT SET.
; THE VALUE WILL BE:
;
;	A TEXT PNTR TO THE FORMULA.
;	A PNTR TO THE ARGUMENT VARIABLE.
;
; FUNCTION NAMES CAN BE LIKE "FNA4".
;
; SUBROUTINE TO SEE IF WE ARE IN DIRECT MODE.
; AND COMPLAIN IF SO.
;
        .org $D3A6
errdir: ldx curlin+1            ;DIR MODE HAS [CURLIN]=0,255
        inx                     ;SO NOW, IS RESULT ZERO?
        bne dimrts              ;YES.
        ldx #errid              ;INPUT DIRECT ERROR CODE.
        .byte $2C
errguf: ldx #erruf              ;USER DEFINED FUNCTION NEVER DEFINED
errgo1: jmp error
        .org $D3B3
def:    jsr getfnm              ;GET A PNTR TO THE FUNCTION.
        jsr errdir
        jsr chkopn              ;MUST HAVE "(".
        lda #128
        sta subflg              ;PROHIBIT SUBSCRIPTED VARIABLES.
        jsr ptrget              ;GET PNTR TO ARGUMENT.
        jsr chknum              ;IS IT A NUMBER?
        jsr chkcls              ;MUST HAVE ")"
        lda #equltk             ;MUST HAVE "=".
        jsr synchr
        pha
                                ;PUT CRAZY BYTE ON.
        lda varpnt+1
        pha
        lda varpnt
        pha
        lda txtptr+1
        pha
        lda txtptr
        pha
        jsr data
        jmp deffin
;
; SUBROUTINE TO GET A PNTR TO A FUNCTION NAME.
;
        .org $D3E1
getfnm: lda #fntk               ;MUST START WITH FN.
        jsr synchr
        ora #128                ;PUT FUNCTION BIT ON.
        sta subflg
        jsr ptrgt2              ;GET POINTER TO FUNCTION OR CREATE ANEW.
        sta defpnt
        sty defpnt+1
        jmp chknum              ;MAKE SURE IT'S NOT A STRING AND RETURN.
        .org $D3F4
fndoer: jsr getfnm              ;GET THE FUNCTION'S NAME.
        lda defpnt+1
        pha
        lda defpnt
        pha
        jsr parchk              ;EVALUATE PARAMETER.
        jsr chknum
        pla
        sta defpnt
        pla
        sta defpnt+1
        ldy #2
        lda (defpnt),y          ;GET POINTER TO VARIABLE.
        sta varpnt              ;SAVE VARIABLE POINTER.
        tax
        iny
        lda (defpnt),y
        beq errguf
        sta varpnt+1
        iny
                                ;SINCE DEF USES ONLY 4.
defstf: lda (varpnt),y
        pha                     ;PUSH IT ALL ON STACK.
        dey                     ;SINCE WE ARE RECURSING MAYBE.
        bpl defstf
        ldy varpnt+1
        jsr movmf               ;PUT CURRENT FAC INTO OUR ARG VARIABLE.
        lda txtptr+1            ;SAVE TEXT POINTER.
        pha
        lda txtptr
        pha
        lda (defpnt),y          ;PNTR TO FUNCTION.
        sta txtptr
        iny
        lda (defpnt),y
        sta txtptr+1
        lda varpnt+1            ;SAVE VARIABLE POINTER.
        pha
        lda varpnt
        pha
        jsr frmnum              ;EVALUATE FORMULA AND CHECK NUMERIC.
        pla
        sta defpnt
        pla
        sta defpnt+1
        jsr chrgot
        beq *+5                 ;IT DIDN'T TERMINATE. HUH?
        jmp snerr
        pla                     ;RESTORE TEXT PNTR.
        sta txtptr
        pla
        sta txtptr+1
deffin: ldy #0
        pla                     ;GET OLD ARG VALUE OFF STACK
        sta (defpnt),y          ;AND PUT IT BACK IN VARIABLE.
        pla
        iny
        sta (defpnt),y
        pla
        iny
        sta (defpnt),y
        pla
        iny
        sta (defpnt),y
        pla
        iny
        sta (defpnt),y
defrts: rts
; ----- String functions -----
;
; THE STR$ FUNCTION TAKES A NUMBER AND GIVES A STRING
; WITH THE CHARACTERS THE OUTPUT OF THE NUMBER
; WOULD HAVE GIVEN.
;
        .org $D465
str:    jsr chknum              ;ARG HAS TO BE NUMERIC.
        ldy #0
        jsr foutc               ;DO ITS OUTPUT.
        pla
        pla
timstr: lda #<lofbuf
        ldy #>lofbuf
        beq strlit              ;SCAN IT AND TURN IT INTO A STRING.
;
; "STRINI" GET STRING SPACE FOR THE CREATION OF A STRING AND
; CREATES A DESCRIPTOR FOR IT IN "DSCTMP".
;
        .org $D475
strini: ldx facmo               ;GET FACMO TO STORE IN DSCPNT.
        ldy facmo+1
        stx dscpnt              ;RETAIN THE DESCRIPTOR POINTER.
        sty dscpnt+1
strspa: jsr getspa              ;GET STRING SPACE.
        stx dsctmp+1            ;SAVE LOCATION.
        sty dsctmp+2
        sta dsctmp              ;SAVE LENGTH.
        rts                     ;ALL DONE.
;
; "STRLT2" TAKES THE STRING LITERAL WHOSE FIRST CHARACTER
; IS POINTED TO BY [Y,A] AND BUILDS A DESCRIPTOR FOR IT.
; THE DESCRIPTOR IS INITIALLY BUILT IN "DSCTMP", BUT "PUTNEW"
; TRANSFERS IT INTO A TEMPORARY AND LEAVES A POINTER
; AT THE TEMPORARY IN FACMO&LO. THE CHARACTERS OTHER THAN
; ZERO THAT TERMINATE THE STRING SHOULD BE SET UP IN "CHARAC"
; AND "ENDCHR". IF THE TERMINATOR IS A QUOTE, THE QUOTE IS SKIPPED
; OVER. LEADING QUOTES SHOULD BE SKIPPED BEFORE JSR. ON RETURN
; THE CHARACTER AFTER THE STRING LITERAL IS POINTED TO
; BY [STRNG2].
;
        .org $D487
strlit: ldx #34                 ;ASSUME STRING ENDS ON QUOTE.
        stx charac
        stx endchr
strlt2: sta strng1              ;SAVE POINTER TO STRING.
        sty strng1+1
        sta dsctmp+1            ;IN CASE NO STRCPY.
        sty dsctmp+2
        ldy #255                ;INITIALIZE CHARACTER COUNT.
strget: iny
        lda (strng1),y          ;GET CHARACTER.
        beq strfi1              ;IF ZERO.
        cmp charac              ;THIS TERMINATOR?
        beq strfin              ;YES.
        cmp endchr
        bne strget              ;LOOK FURTHER.
strfin: cmp #34                 ;QUOTE?
        beq strfi2
strfi1: clc                     ;NO, BACK UP.
strfi2: sty dsctmp              ;RETAIN COUNT.
        tya
        adc strng1              ;WISHING TO SET [TXTPTR].
        sta strng2
        ldx strng1+1
        bcc strst2
        inx
strst2: stx strng2+1
        lda strng1+1            ;IF PAGE 0, COPY SINCE IT IS EITHER
                                ;A STRING CONSTANT IN BUF OR A STR$
                                ;RESULT IN LOFBUF
        beq strcp
        cmp #>buf
        bne putnew
strcp:  tya
        jsr strini
        ldx strng1
        ldy strng1+1
        jsr movstr              ;MOVE STRING.
;
; SOME STRING FUNCTION IS RETURNING A RESULT IN DSCTMP.
; SETUP A TEMP DESCRIPTOR WITH DSCTMP IN IT.
; PUT A POINTER TO THE DESCRIPTOR IN FACMO&LO AND FLAG THE
; RESULT AS TYPE STRING.
;
        .org $D4CA
putnew: ldx temppt              ;POINTER TO FIRST FREE TEMP.
        cpx #tempst+strsiz*numtmp
        bne putnw1
        ldx #errst              ;STRING TEMPORARY ERROR.
errgo2: jmp error               ;GO TELL HIM.
putnw1: lda dsctmp
        sta 0,x
        lda dsctmp+1
        sta 1,x
        lda dsctmp+2
        sta 2,x
        ldy #0
        stx facmo
        sty facmo+1
        sty facov
        dey
        sty valtyp              ;TYPE IS "STRING".
        stx lastpt              ;SET POINTER TO LAST-USED TEMP.
        inx
        inx
        inx                     ;POINT FURTHER.
        stx temppt              ;SAVE POINTER TO NEXT TEMP IF ANY.
        rts                     ;ALL DONE.
;
; GETSPA - GET SPACE FOR CHARACTER STRING.
; MAY FORCE GARBAGE COLLECTION.
;
; # OF CHARACTERS (BYTES) IN ACCA.
; RETURNS WITH POINTER IN [Y,X]. OTHERWISE (IF CAN'T GET
; SPACE) BLOWS OFF TO "OUT OF STRING SPACE" TYPE ERROR.
; ALSO PRESERVES [ACCA] AND SETS [FRESPC]=[Y,X]=PNTR AT SPACE.
;
        .org $D4F4
getspa: lsr garbfl              ;SIGNAL NO GARBAGE COLLECTION YET.
tryag2: pha                     ;SAVE FOR LATER.
        eor #255
        sec                     ;ADD ONE TO COMPLETE NEGATION.
        adc fretop
        ldy fretop+1
        bcs tryag3
        dey
tryag3: cpy strend+1            ;COMPARE HIGH ORDERS.
        bcc garbag              ;MAKE ROOM FOR MORE.
        bne strfre              ;SAVE NEW FRETOP.
        cmp strend              ;COMPARE LOW ORDERS.
        bcc garbag              ;CLEAN UP.
strfre: sta fretop              ;SAVE NEW [FRETOP].
        sty fretop+1
        sta frespc              ;PUT IT THERE OLD MAN.
        sty frespc+1
        tax                     ;PRESERVE A IN X.
        pla                     ;GET COUNT BACK IN ACCA.
        rts                     ;ALL DONE.
garbag: ldx #errom              ;"OUT OF STRING SPACE"
        lda garbfl
        bmi errgo2
        jsr garba2
        lda #128
        sta garbfl
        pla                     ;GET BACK STRING LENGTH.
        bne tryag2              ;ALWAYS BRANCHES.
        .org $D526
garba2:                         ;START FROM TOP DOWN.
        ldx memsiz
        lda memsiz+1
fndvar: stx fretop              ;LIKE SO.
        sta fretop+1
        ldy #0
        sty grbpnt+1
        sty grbpnt              ;BOTH BYTES SET TO ZERO (FIX BUG)
        lda strend
        ldx strend+1
        sta grbtop
        stx grbtop+1
        lda #<tempst
        ldx #>tempst
        sta index1
        stx index1+1
tvar:   cmp temppt              ;DONE WITH TEMPS?
        beq svars               ;YEP.
        jsr dvar
        beq tvar                ;LOOP.
svars:  lda #6+addprc
        sta four6
        lda vartab              ;GET START OF SIMPLE VARIABLES.
        ldx vartab+1
        sta index1
        stx index1+1
svar:   cpx arytab+1            ;DONE WITH SIMPLE VARIABLES?
        bne svargo              ;NO.
        cmp arytab
        beq aryvar              ;YEP.
svargo: jsr dvars               ;DO IT , AGAIN.
        beq svar                ;LOOP.
aryvar: sta arypnt              ;SAVE FOR ADDITION.
        stx arypnt+1
        lda #strsiz
        sta four6
aryva2: lda arypnt              ;GET THE POINTER TO VARIABLE.
        ldx arypnt+1
aryva3: cpx strend+1            ;DONE WITH ARRAYS?
        bne aryvgo              ;NO.
        cmp strend
        bne *+5                 ;YES, GO FINISH UP.
        jmp grbpas
aryvgo: sta index1
        stx index1+1
        ldy #1-addprc
        lda (index1),y
        tax
        iny
        lda (index1),y
        php
        iny
        lda (index1),y
        adc arypnt
        sta arypnt              ;FORM POINTER TO NEXT ARRAY VAR.
        iny
        lda (index1),y
        adc arypnt+1
        sta arypnt+1
        plp
        bpl aryva2
        txa
        bmi aryva2
        iny
        lda (index1),y
        ldy #0                  ;RESET INDEX Y.
        asl a
        adc #5                  ;CARRY IS OFF AND OFF AFTER ADD.
        adc index1
        sta index1
        bcc aryget
        inc index1+1
aryget: ldx index1+1
arystr: cpx arypnt+1            ;END OF THE ARRAY?
        bne gogo
        cmp arypnt
        beq aryva3              ;YES.
gogo:   jsr dvar
        beq arystr              ;CYCLE.
dvars:
        lda (index1),y
        bmi dvarts
        iny
        lda (index1),y
        bpl dvarts
        iny
dvar:   lda (index1),y          ;IS LENGTH=0?
        beq dvarts              ;YES, RETURN.
        iny
        lda (index1),y          ;GET LOW(ADR).
        tax
        iny
        lda (index1),y
        cmp fretop+1            ;COMPARE HIGHS.
        bcc dvar2               ;IF THIS STRING'S PNTR .GE. [FRETOP]
        bne dvarts              ;NO NEED TO MESS WITH IT FURTHER.
        cpx fretop              ;COMPARE LOWS.
        bcs dvarts
dvar2:  cmp grbtop+1
        bcc dvarts              ;IF THIS STRING IS BELOW PREVIOUS,
                                ;FORGET IT.
        bne dvar3
        cpx grbtop              ;COMPARE LOW ORDERS.
        bcc dvarts              ;[X,A] .LE. [GRBTOP].
dvar3:  stx grbtop
        sta grbtop+1
        lda index1
        ldx index1+1
        sta grbpnt
        stx grbpnt+1
        lda four6
        sta size
dvarts: lda four6
        clc
        adc index1
        sta index1
        bcc grbrts
        inc index1+1
grbrts: ldx index1+1
        ldy #0
        rts                     ;DONE.
;
; HERE WHEN MADE ONE COMPLETE PASS THROUGH STRING VARIABLES.
;
grbpas: lda grbpnt+1            ;VARIABLE POINTER.
        ora grbpnt
        beq grbrts              ;ALL DONE.
        lda size
        and #4                  ;LEAVES C OFF.
        lsr a
        tay
        sta size
        lda (grbpnt),y
                                ;NOTE: GRBTOP=LOWTR SO NO NEED TO SET LOWTR.
        adc lowtr
        sta hightr
        lda lowtr+1
        adc #0
        sta hightr+1
        lda fretop
        ldx fretop+1
        sta highds              ;WHERE IT ALL GOES.
        stx highds+1
        jsr bltuc
        ldy size
        iny
        lda highds              ;GET POSITION OF START OF RESULT.
        sta (grbpnt),y
        tax
        inc highds+1
        lda highds+1
        iny
        sta (grbpnt),y          ;CHANGE ADDR OF STRING IN VAR.
        jmp fndvar              ;GO TO FNDVAR WITH SOMETHING FOR
;[FRETOP].
;
; THE FOLLOWING ROUTINE CONCATENATES TWO STRINGS.
; THE FAC CONTAINS THE FIRST ONE AT THIS POINT.
; [TXTPTR] POINTS TO THE + SIGN.
;
        .org $D63D
cat:    lda faclo               ;PSH HIGH ORDER ONTO STACK.
        pha
        lda facmo               ;AND THE LOW.
        pha
        jsr eval                ;CAN COME BACK HERE SINCE
                                ;OPERATOR IS KNOWN.
        jsr chkstr              ;RESULT MUST BE STRING.
        pla
        sta strng1              ;GET HIGH ORDER OF OLD DESC.
        pla
        sta strng1+1
        ldy #0
        lda (strng1),y          ;GET LENGTH OF OLD STRING.
        clc
        adc (facmo),y
        bcc sizeok              ;RESULT IS LESS THAN 256.
        ldx #errls              ;ERROR "LONG STRING".
        jmp error
sizeok: jsr strini              ;INITIALIZE STRING.
        jsr movins              ;MOVE IT.
        lda dscpnt              ;GET POINTER TO SECOND.
        ldy dscpnt+1
        jsr fretmp              ;FREE IT.
        jsr movdo
        lda strng1
        ldy strng1+1
        jsr fretmp
        jsr putnew
        jmp tstop               ;"CAT" REENTERS FORM EVAL AT TSTOP.
        .org $D67A
movins: ldy #0                  ;GET ADDR OF STRING.
        lda (strng1),y
        pha
        iny
        lda (strng1),y
        tax
        iny
        lda (strng1),y
        tay
        pla
movstr: stx index
        sty index+1
movdo:  tay
        beq mvdone
        pha
movlp:  dey
        lda (index),y
        sta (frespc),y
qmove:  tya
        bne movlp
        pla
mvdone: clc
        adc frespc
        sta frespc
        bcc mvstrt
        inc frespc+1
mvstrt: rts
;
; "FRETMP" IS PASSED A STRING DESCRIPTOR PNTR IN [Y,A].
; A CHECK IS MADE TO SEE IF THE STRING DESCRIPTOR POINTS TO THE LAST
; TEMPORARY DESCRIPTOR ALLOCATED BY PUTNEW.
; IF SO, THE TEMPORARY IS FREED UP BY THE UPDATING OF [TEMPPT].
; IF A TEMP IS FREED UP, A FURTHER CHECK SEES IF THE STRING DATA THAT
; THAT STRING TEMP PNT'D TO IS THE LOWEST PART OF STRING SPACE IN USE.
; IF SO, [FRETOP] IS UPDATED TO REFLECT THE FACT THE FACT THAT THE SPACE
; IS NO LONGER IN USE.
; THE ADDR OF THE ACTUAL STRING IS RETURNED IN [Y,X] AND
; ITS LENGTH IN ACCA.
;
        .org $D6A3
frestr: jsr chkstr              ;MAKE SURE ITS A STRING.
frefac: lda facmo               ;FREE UP STR PNT'D TO BY FAC.
        ldy facmo+1
fretmp: sta index               ;GET LENGTH FOR LATER.
        sty index+1
        jsr fretms              ;FREE UP THE TEMPORARY DESC.
        php                     ;SAVE CODES.
        ldy #0                  ;PREP TO GET STUFF.
        lda (index),y           ;GET COUNT AND
        pha                     ;SAVE IT.
        iny
        lda (index),y
        tax                     ;SAVE LOW ORDER.
        iny
        lda (index),y
        tay                     ;SAVE HIGH ORDER.
        pla
        plp                     ;RETURN STATUS.
        bne fretrt
        cpy fretop+1            ;STRING IS LAST ONE IN?
        bne fretrt
        cpx fretop
        bne fretrt
        pha
        clc
        adc fretop
        sta fretop
        bcc frepla
        inc fretop+1
frepla: pla                     ;GET COUNT BACK.
fretrt: stx index               ;SAVE FOR LATER USE.
        sty index+1
        rts
        .org $D6DB
fretms: cpy lastpt+1            ;LAST ENTRY TO TEMP?
        bne frerts
        cmp lastpt
        bne frerts
        sta temppt
        sbc #strsiz             ;POINT TO LAST ONE.
        sta lastpt              ;UPDATE TEMP PNTR.
        ldy #0                  ;ALSO CLEARS ZFLG SO WE DO REST OF FRETMP.
frerts: rts                     ;ALL DONE.
;
; CHR$(#) CREATES A STRING WHICH CONTAINS AS ITS ONLY
; CHARACTER THE ASCII EQUIVALENT OF THE INTEGER ARGUMENT (#)
; WHICH MUST BE .LT. 255.
;
        .org $D6EC
chr:    jsr conint              ;GET INTEGER IN RANGE.
        txa
        pha
        lda #1                  ;ONE-CHARACTER STRING.
        jsr strspa              ;GET SPACE FOR STRING.
        pla
        ldy #0
        sta (dsctmp+1),y
        pla                     ;GET RID OF "CHKNUM" RETURN ADDR.
        pla
rlzret: jmp putnew              ;SETUP FAC TO POINT TO DESC.
;
; THE FOLLOWING IS THE LEFT$($,#) FUNCTION.
; IT TAKES THE LEFTMOST # CHARACTERS OF THE STRING.
; IF # .GT. THE LEN OF THE STRING, IT RETURNS THE WHOLE STRING.
;
        .org $D700
left:   jsr pream               ;TEST PARAMETERS.
        cmp (dscpnt),y
        tya
rleft:  bcc rleft1
        lda (dscpnt),y
        tax                     ;PUT LENGTH INTO X.
        tya                     ;ZERO A, THE OFFSET.
rleft1: pha                     ;SAVE OFFSET.
rleft2: txa
rleft3: pha                     ;SAVE LENGTH.
        jsr strspa              ;GET SPACE.
        lda dscpnt
        ldy dscpnt+1
        jsr fretmp
        pla
        tay
        pla
        clc
        adc index               ;COMPUTE WHERE TO COPY.
        sta index
        bcc pulmor
        inc index+1
pulmor: tya
        jsr movdo               ;GO MOVE IT.
        jmp putnew
        .org $D72C
right:  jsr pream
        clc                     ;[LENGTH DES'D]-[LENGTH]-1.
        sbc (dscpnt),y
        eor #255                ;NEGATE.
        jmp rleft
;
; MID ($,#) RETURNS STRING WITH CHARS FROM # POSITION
; ONWARD. IF # .GT. LEN ($) THEN RETURN NULL STRING.
; MID ($,#,#) RETURNS STRING WITH CHARACTERS FROM
; # POSITION FOR #2 CHARACTERS. IF #2 GOES PAST END OF STRING
; RETURN AS MUCH AS POSSIBLE.
;
        .org $D737
mid:    lda #255                ;DEFAULT.
        sta faclo               ;SAVE FOR LATER COMPARE.
        jsr chrgot              ;GET CURRENT CHARACTER.
        cmp #41                 ;IS IT A RIGHT PAREN )?
        beq mid2                ;NO THIRD PARAM.
        jsr chkcom              ;MUST HAVE COMMA.
        jsr getbyt              ;GET THE LENGTH INTO "FACLO".
mid2:   jsr pream               ;CHECK IT OUT.
        beq gofuc               ;THERE IS NO POSTION 0
        dex                     ;COMPUTE OFFSET.
        txa
        pha                     ;PRSERVE AWHILE.
        clc
        ldx #0
        sbc (dscpnt),y          ;GET LENGTH OF WHAT'S LEFT.
        bcs rleft2              ;GIVE NULL STRING.
        eor #255                ;IN SUB C WAS 0 SO JUST COMPLEMENT.
        cmp faclo               ;GREATER THAN WHAT'S DESIRED?
        bcc rleft3              ;NO, COPY THAT MUCH.
        lda faclo               ;GET LENGTH OF WHAT'S DESIRED.
        bcs rleft3              ;COPY IT.
;
; USED BY RIGHT$, LEFT$, MID$ FOR PARAMETER CHECKING AND SETUP.
;
        .org $D761
pream:  jsr chkcls              ;PARAM LIST SHOULD END.
        pla                     ;GET THE RETURN ADDRESS INTO
        tay                     ;[JMPER+1,Y]
        pla
        sta jmper+1
        pla                     ;GET RID OF FINGO'S JSR RET ADDR.
        pla
        pla                     ;GET LENGTH.
        tax
        pla
        sta dscpnt
        pla
        sta dscpnt+1
        lda jmper+1             ;PUT RETURN ADDRESS BACK ON
        pha
        tya
        pha
        ldy #0
        txa
        rts
;
; THE FUNCTION LEN($) RETURNS THE LENGTH OF THE STRING
; PASSED AS AN ARGUMENT.
;
        .org $D77C
len:    jsr len1
        jmp sngflt
len1:   jsr frestr              ;FREE UP STRING.
        ldx #0
        stx valtyp              ;FORCE NUMERIC.
        tay                     ;SET CODES ON LENGTH.
        rts                     ;DONE.
;
; THE FOLLOWING IS THE ASC($) FUNCTION. IT RETURNS
; AN INTEGER WHICH IS THE DECIMAL ASCII EQUIVALENT.
;
        .org $D78B
asc:    jsr len1
        beq gofuc               ;NULL STRING, BAD ARG.
        ldy #0
        lda (index1),y          ;GET CHARACTER.
        tay
        jmp sngflt
gofuc:  jmp fcerr               ;YES.
        .org $D79B
gtbytc: jsr chrget
getbyt: jsr frmnum              ;READ FORMULA INTO FAC.
conint: jsr posint              ;CONVERT THE FAC TO A SINGLE BYTE INT.
        ldx facmo
        bne gofuc               ;RESULT MUST BE .LE. 255.
        ldx faclo
chrgo2: jmp chrgot              ;SET CONDITION CODES ON TERMINATOR.
;
; THE "VAL" FUNCTION TAKES A STRING AND TURNS IT INTO
; A NUMBER BY INTERPRETING THE ASCII DIGITS ETCQ
; EXCEPT FOR THE PROBLEM THAT A TERMINATOR MUST BE SUPPLIED
; BY REPLACING THE CHARACTER BEYOND THE STRING, VAL IS MERELY
; A CALL TO FLOATING POINT INPUT ("FIN").
;
        .org $D7AD
val:    jsr len1                ;DO SETUP. SET RESULT=NUMERIC.
        bne *+5                 ;ZERO THE FAC ON A NULL STRING
        jmp zerofc
        ldx txtptr
        ldy txtptr+1
        stx strng2              ;SAVE FOR LATER.
        sty strng2+1
        ldx index1
        stx txtptr
        clc
        adc index1
        sta index2
        ldx index1+1
        stx txtptr+1
        bcc val2                ;NO CARRY, NO INC.
        inx
val2:   stx index2+1
        ldy #0
        lda (index2),y          ;PRESERVE CHARACTER.
        pha
        tya                     ;SET A TERMINATOR.
        sta (index2),y
        jsr chrgot              ;GET CHARACTER PNT'D TO AND SET FLAGS.
        jsr fin
        pla                     ;GET PRES'D CHARACTER.
        ldy #0
        sta (index2),y          ;STUFF IT BACK.
st2txt: ldx strng2
        ldy strng2+1
        stx txtptr
        sty txtptr+1
valrts: rts                     ;ALL DONE WITH STRINGS.
; ----- Peek, poke, and fnwait -----
        .org $D7EB
getnum: jsr frmnum              ;GET ADDRESS.
        jsr getadr              ;GET THAT LOCATION.
combyt: jsr chkcom              ;CHECK FOR A COMMA.
        jmp getbyt              ;GET SOMETHING TO STORE AND RETURN.
        .org $D7F7
getadr: lda facsgn              ;EXAMINE SIGN.
        bmi gofuc               ;FUNCTION CALL ERROR.
        lda facexp              ;EXAMINE EXPONENT.
        cmp #145
        bcs gofuc               ;FUNCTION CALL ERROR.
        jsr qint                ;INTEGERIZE IT.
        lda facmo
        ldy facmo+1
        sty poker
        sta poker+1
        rts                     ;IT'S DONE !.
        .org $D80D
peek:   lda poker+1
        pha
        lda poker
        pha
        jsr getadr
        ldy #0

getcon: lda (poker),y           ;GET THAT BYTE.
        tay
dosgfl: pla
        sta poker
        pla
        sta poker+1
        jmp sngflt              ;FLOAT IT.
        .org $D824
poke:   jsr getnum
        txa
        ldy #0
        sta (poker),y           ;STORE VALUE AWAY.
        rts                     ;SCANNED  EVERYTHING.
; THE WAIT LOCATION,MASK1,MASK2 STATEMENT WAITS UNTIL THE CONTENTS
; OF LOCATION IS NONZERO WHEN XORED WITH MASK2
; AND THEN ANDED WITH MASK1. IF MASK2 IS NOT PRESENT, IT
; IS ASSUMED TO BE ZERO.
        .org $D82D
fnwait: jsr getnum
        stx andmsk
        ldx #0
        jsr chrgot
        beq stordo
        jsr combyt              ;GET MASK2.
stordo: stx eormsk
        ldy #0
waiter: lda (poker),y
        eor eormsk
        and andmsk
        beq waiter
zerrts: rts                     ;GOT A NONZERO.
; ----- Floating point math package configuration -----
                                ;THROUGHOUT THE MATH PACKAGE.
; ----- Floating point addition and subtraction -----
        .org $D849
faddh:  lda #<fhalf             ;ENTRY TO ADD 1/2.
        ldy #>fhalf
        jmp fadd                ;UNPACK AND GO ADD IT.
fsub:   jsr conupk              ;UNPACK ARGUMENT INTO ARG.
fsubt:  lda facsgn
        eor #$FF                ;COMPLEMENT IT.
        sta facsgn
        eor argsgn              ;COMPLEMENT ARISGN.
        sta arisgn
        lda facexp              ;SET CODES ON FACEXP.
        jmp faddt               ;[Y]=ARGEXP..

fadd5:  jsr shiftr              ;DO A LONG SHIFT.
        bcc fadd4               ;CONTINUE WITH ADDITION.
        .org $D867
fadd:   jsr conupk
faddt:  bne *+5                 ;IF FAC=0, RESULT IS IN ARG.
        jmp movfa
        ldx facov
        stx oldov
        ldx #argexp             ;DEFAULT IS SHIFT ARGUMENT.
        lda argexp              ;IF ARG=0, FAC IS RESULT.
faddc:  tay                     ;ALSO COPY ACCA INTO ACCY.
        beq zerrts              ;RETURN.
        sec
        sbc facexp
        beq fadd4               ;NO SHIFTING.
        bcc fadda               ;BR IF ARGEXP.LT.FACEXP.
        sty facexp              ;RESULTING EXPONENT.
        ldy argsgn              ;SINCE ARG IS BIGGER, IT'S
        sty facsgn              ;SIGN IS SIGN OF RESULT.
        eor #$FF                ;SHIFT A NEGATIVE NUMBER OF PLACES.
        adc #$00                ;COMPLETE NEGATION. W/ C=1.
        ldy #$00                ;ZERO OLDOV.
        sty oldov
        ldx #fac                ;SHIFT THE FAC INSTEAD.
        bne fadd1
fadda:  ldy #$00
        sty facov
fadd1:  cmp #256-$07            ;FOR SPEED AND NECESSITY.  GETS
                                ;MOST LIKELY CASE TO SHIFTR FASTEST
                                ;AND ALLOWS SHIFTING OF NEG NUMS
                                ;BY "QINT".
        bmi fadd5               ;SHIFT BIG.
        tay
        lda facov               ;SET FACOV.
        lsr $01,x               ;GETS 0 IN MOST SIG BIT.
        jsr rolshf              ;DO THE ROLLING.
fadd4:  bit arisgn              ;GET RESULTING SIGN.
        bpl fadd2               ;IF POSITIVE, ADD.
                                ;CARRY IS CLEAR.
fadd3:  ldy #facexp
        cpx #argexp             ;FAC IS BIGGER.
        beq subit
        ldy #argexp             ;ARG IS BIGGER.
subit:  sec
        eor #$FF
        adc oldov
        sta facov
        lda $03+addprc,y
        sbc $03+addprc,x
        sta faclo
        lda $02+addprc,y
        sbc $02+addprc,x
        sta facmo
        lda $02,y
        sbc $02,x
        sta facmoh
        lda $01,y
        sbc $01,x
        sta facho
fadflt: bcs normal              ;HERE IF SIGNS DIFFER. IF CARRY,
                                ;FAC IS SET OK.
        jsr negfac              ;NEGATE [FAC].
        .org $D8D7
normal: ldy #$00
        tya
        clc
norm3:  ldx facho
        bne norm1
        ldx facho+$01           ;SHIFT 8 BITS AT A TIME FOR SPEED.
        stx facho
        ldx facmoh+$01
        stx facmoh
        ldx facmo+$01
        stx facmo
        ldx facov
        stx faclo
        sty facov
        adc #$08
        cmp #$08*addprc+$18
        bne norm3
        .org $D8F7
zerofc: lda #$00                ;NOT NEED BY NORMAL BUT BY OTHERS.
zerof1: sta facexp              ;NUMBER MUST BE ZERO.
zeroml: sta facsgn              ;MAKE SIGN POSITIVE.
        rts                     ;ALL DONE.
fadd2:  adc oldov
        sta facov
        lda faclo
        adc arglo
        sta faclo
        lda facmo
        adc argmo
        sta facmo
        lda facmoh
        adc argmoh
        sta facmoh
        lda facho
        adc argho
        sta facho
        jmp squeez              ;GO ROUND IF SIGNS SAME.
norm2:  adc #$01                ;DECREMENT SHIFT COUNT.
        asl facov               ;SHIFT ALL LEFT ONE BIT.
        rol faclo
        rol facmo
        rol facmoh
        rol facho
norm1:  bpl norm2               ;IF MSB=0 SHIFT AGAIN.
        sec
        sbc facexp
        bcs zerofc
        eor #$FF
        adc #$01                ;COMPLEMENT.
        sta facexp
squeez: bcc rndrts              ;BITS TO SHIFT?
rndshf: inc facexp
        beq overr
        ror facho
        ror facmoh
        ror facmo
        ror faclo
        ror facov
rndrts: rts                     ;ALL DONE ADDING.
        .org $D947
negfac: lda facsgn              ;COMPLEMENT FAC	 ENTIRELY.
        eor #$FF
        sta facsgn
negfch: lda facho               ;COMPLEMENT JUST THE NUMBER.
        eor #$FF
        sta facho
        lda facmoh
        eor #$FF
        sta facmoh
        lda facmo
        eor #$FF
        sta facmo
        lda faclo
        eor #$FF
        sta faclo
        lda facov
        eor #$FF
        sta facov
        inc facov
        bne incfrt
incfac: inc faclo
        bne incfrt
        inc facmo
        bne incfrt              ;IF NO CARRY, RETURN.
        inc facmoh
        bne incfrt
        inc facho               ;CARRY INCREMENT.
incfrt: rts
        .org $D97E
overr:  ldx #errov
        jmp error               ;TELL USER.
;
; "SHIFTR" SHIFTS [X+1:X+3] [-ACCA]  BITS RIGHT.
; SHIFTS BYTES TO START WITH IF POSSIBLE.
;
        .org $D983
mulshf: ldx #resho-$01          ;ENTRY POINT FOR MULTIPLIER.
shftr2: ldy $03+addprc,x        ;SHIFT BYTES FIRST.
        sty facov
        ldy $03,x
        sty $04,x
        ldy $02,x               ;GET MO.
        sty $03,x               ;STORE LO.
        ldy $01,x               ;GET HO.
        sty $02,x               ;STORE MO.
        ldy bits
        sty $01,x               ;STORE HO.
shiftr: adc #$08
        bmi shftr2
        beq shftr2
        sbc #$08                ;C CAN BE EITHER 1,0 AND IT WORKS.
        tay
        lda facov
        bcs shftrt              ;EQUIV TO BEQ HERE.
shftr3: asl $01,x
        bcc shftr4
        inc $01,x
shftr4: ror $01,x
        ror $01,x
                                ;YES, TWO OF THEM.
rolshf:
        ror $02,x
        ror $03,x
        ror $04,x
                                ;ONE MO TIME.
        ror a
                                ;ROTATE ARGUMENT 1 BIT RIGHT.
shftr7: iny
        bne shftr3              ;$$$ ( MOST EXPENSIVE ! )
shftrt: clc                     ;CLEAR OUTPUT OF FACOV.
        rts
; ----- Natural log function -----
;
; CALCULATION IS BY:
; LN(F*2^N)=(N+LOG2(F))*LN(2)
; AN APPROXIMATION POLYNOMIAL IS USED TO CALCULATE LOG2(F).
;  CONSTANTS USED BY LOG:
        .org $D9BC
fone:   .byte $81               ; 1.0
        .byte $00
        .byte $00
        .byte $00
        .byte $00
logcn2: .byte $03               ;DEGREE-1
        .byte $7F               ;.43425594188
        .byte $5E
        .byte $56
        .byte $CB
        .byte $79
        .byte $80               ; .57658454134
        .byte $13
        .byte $9B
        .byte $0B
        .byte $64
        .byte $80               ; .96180075921
        .byte $76
        .byte $38
        .byte $93
        .byte $16
        .byte $82               ; 2.8853900728
        .byte $38
        .byte $AA
        .byte $3B
        .byte $20
sqrhlf: .byte $80               ; SQR(0.5)
        .byte $35
        .byte $04
        .byte $F3
        .byte $34
sqrtwo: .byte $81               ; SQR(2.0)
        .byte $35
        .byte $04
        .byte $F3
        .byte $34
neghlf: .byte $80               ; -1/2
        .byte $80
        .byte $00
        .byte $00
        .byte $00
log2:   .byte $80               ; LN(2)
        .byte $31
        .byte $72
        .byte $17
        .byte $F8
        .org $D9EA
log:    jsr sign                ;IS IT POSITIVE?
        beq logerr
        bpl log1
logerr: jmp fcerr               ;CAN'T TOLERATE NEG OR ZERO.
log1:   lda facexp              ;GET EXPONENT INTO ACCA.
        sbc #$7F                ;REMOVE BIAS. (CARRY IS OFF)
        pha                     ;SAVE AWHILE.
        lda #$80
        sta facexp              ;RESULT IS FAC IN RANGE [0.5,1].
        lda #<sqrhlf            ;GET POINTER TO SQR(0.5).
        ldy #>sqrhlf
; CALCULATE (F-SQR(.5))/(F+SQR(.5))
        jsr fadd                ;ADD TO FAC.
        lda #<sqrtwo            ;GET SQR(2.).
        ldy #>sqrtwo
        jsr fdiv
        lda #<fone
        ldy #>fone
        jsr fsub
        lda #<logcn2
        ldy #>logcn2
        jsr polyx               ;EVALUATE APPROXIMATION POLYNOMIAL.
        lda #<neghlf            ;ADD IN LAST CONSTANT.
        ldy #>neghlf
        jsr fadd
        pla                     ;GET EXPONENT BACK.
        jsr finlog              ;ADD IT IN.
mulln2: lda #<log2              ;MULTIPLY RESULT BY LOG(2.0).
        ldy #>log2
;	JMP	FMULT		;MULTIPLY TOGETHER.
; ----- Floating multiplication and division -----
                                ;MULTIPLICATION		FAC:=ARG*FAC.
        .org $DA28
fmult:  jsr conupk              ;UNPACK THE CONSTANT INTO ARG FOR USE.
fmultt: bne *+5                 ;IF FAC=0, RETURN. FAC IS SET.
        jmp multrt
        jsr muldiv              ;FIX UP THE EXPONENTS.
        lda #$00                ;TO CLEAR RESULT.
        sta resho
        sta resmoh
        sta resmo
        sta reslo
        lda facov
        jsr mltply
        lda faclo               ;MLTPLY ARG BY FACLO.
        jsr mltply
        lda facmo               ;MLTPLY ARG BY FACMO.
        jsr mltply
        lda facmoh
        jsr mltply
        lda facho               ;MLTPLY ARG BY FACHO.
        jsr mltpl1
        jmp movfr               ;MOVE RESULT INTO FAC,
                                ;NORMALIZE RESULT, AND RETURN.
        .org $DA59
mltply: bne *+5                 ;SHIFT RESULT RIGHT 1 BYTE.
        jmp mulshf
mltpl1: lsr a
        ora #$80
mltpl2: tay
        bcc mltpl3              ;IT MULT BIT=0, JUST SHIFT.
        clc
        lda reslo
        adc arglo
        sta reslo
        lda resmo
        adc argmo
        sta resmo
        lda resmoh
        adc argmoh
        sta resmoh
        lda resho
        adc argho
        sta resho
mltpl3: ror resho
        ror resmoh
        ror resmo
        ror reslo
        ror facov               ;SAVE FOR ROUNDING.
        tya
        lsr a                   ;CLEAR MSB SO WE GET A CLOSER TO 0.
        bne mltpl2              ;SLOW AS A TURTLE !
multrt: rts
                                ;ROUTINE TO UNPACK MEMORY INTO ARG.
        .org $DA8C
conupk: sta index1
        sty index1+1
        ldy #$03+addprc
        lda (index1),y
        sta arglo
        dey
        lda (index1),y
        sta argmo
        dey
        lda (index1),y
        sta argmoh
        dey
        lda (index1),y
        sta argsgn
        eor facsgn
        sta arisgn
        lda argsgn
        ora #$80
        sta argho
        dey
        lda (index1),y
        sta argexp
        lda facexp              ;SET CODES OF FACEXP.
        rts
                                ;CHECK SPECIAL CASES AND ADD EXPONENTS FOR FMULT, FDIV.
        .org $DAB7
muldiv: lda argexp              ;EXP OF ARG=0?
mldexp: beq zeremv              ;SO WE GET ZERO EXPONENT.
        clc
        adc facexp              ;RESULT IS IN ACCA.
        bcc tryoff              ;FIND [C] XOR [N].
        bmi goover              ;OVERFLOW IF BITS MATCH.
        clc
        .byte $2C
tryoff: bpl zeremv              ;UNDERFLOW.
        adc #$80                ;ADD BIAS.
        sta facexp
        bne *+5                 ;ZERO THE REST OF IT.
        jmp zeroml
        lda arisgn
        sta facsgn              ;ARISGN IS RESULT'S SIGN.
        rts                     ;DONE.
mldvex: lda facsgn              ;GET SIGN.
        eor #$FF                ;COMPLEMENT IT.
        bmi goover
zeremv: pla                     ;GET ADDR OFF STACK.
        pla
        jmp zerofc              ;UNDERFLOW.
goover: jmp overr               ;OVERFLOW.
                                ;MULTIPLY FAC BY 10.
        .org $DAE2
mul10:  jsr movaf               ;COPY FAC INTO ARG.
        tax
        beq mul10r              ;IF [FAC]=0, GOT ANSWER.
        clc
        adc #$02                ;AUGMENT EXP BY 2.
        bcs goover              ;OVERFLOW.
finml6: ldx #$00
        stx arisgn              ;SIGNS ARE SAME.
        jsr faddc               ;ADD TOGETHER.
        inc facexp              ;MULTIPLY BY TWO.
        beq goover              ;OVERFLOW.
mul10r: rts
; DIVIDE FAC BY 10.
tenzc:  .byte $84
        .byte $20
        .byte $00
        .byte $00
        .byte $00
        .org $DAFE
div10:  jsr movaf               ;MOVE FAC TO ARG.
        lda #<tenzc             ;POINT TO CONSTANT OF 10.0
        ldy #>tenzc
        ldx #$00                ;SIGNS ARE BOTH POSITIVE.
fdivf:  stx arisgn
        jsr movfm               ;PUT IT INTO FAC.
        jmp fdivt               ;SKIP OVER NEXT TWO BYTES.
        .org $DB0F
fdiv:   jsr conupk              ;UNPACK CONSTANT.
fdivt:  beq dv0err              ;CAN'T DIVIDE BY ZERO !
                                ;(NOT ENOUGH ROOM TO STORE RESULT.)
        jsr round               ;TAKE FACOV INTO ACCT IN FAC.
        lda #$00                ;NEGATE FACEXP.
        sec
        sbc facexp
        sta facexp
        jsr muldiv              ;FIX UP EXPONENTS.
        inc facexp              ;SCALE IT RIGHT.
        beq goover              ;OVERFLOW.
        ldx #256-$03-addprc     ;SETUP PROCEDURE.
        lda #$01
divide:                         ;THIS IS THE BEST CODE IN THE WHOLE PILE.
        ldy argho               ;SEE WHAT RELATION HOLDS.
        cpy facho
        bne savquo              ;[C]=0,1. N(C=0)=0.
        ldy argmoh
        cpy facmoh
        bne savquo
        ldy argmo
        cpy facmo
        bne savquo
        ldy arglo
        cpy faclo
savquo: php
        rol a                   ;SAVE RESULT.
        bcc qshft               ;IF NOT DONE, CONTINUE.
        inx
        sta reslo,x
        beq ld100
        bpl divnrm              ;NOTE THIS REQ 1 MO RAM THEN NECESS.
        lda #$01
qshft:  plp                     ;RETURN CONDITION CODES.
        bcs divsub              ;FAC .LE. ARG.
shfarg: asl arglo               ;SHIFT ARG ONE PLACE LEFT.
        rol argmo
        rol argmoh
        rol argho
        bcs savquo              ;SAVE A RESULT OF ONE FOR THIS POSITION
                                ;AND DIVIDE.
        bmi divide              ;IF MSB ON, GO DECIDE WHETHER TO SUB.
        bpl savquo
divsub: tay                     ;NOTICE C MUST BE ON HERE.
        lda arglo
        sbc faclo
        sta arglo
        lda argmo
        sbc facmo
        sta argmo
        lda argmoh
        sbc facmoh
        sta argmoh
        lda argho
        sbc facho
        sta argho
        tya
        jmp shfarg
ld100:  lda #$40                ;ONLY WANT TWO MORE BITS.
        bne qshft               ;ALWAYS BRANCHES.
divnrm:
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
                                ;GET LAST TWO BITS INTO MSB AND B6.
        sta facov
        plp                     ;TO GET GARBAGE OFF STACK.
        jmp movfr               ;MOVE RESULT INTO FAC, THEN
                                ;NORMALIZE RESULT AND RETURN.
dv0err: ldx #errdv0
        jmp error
; ----- Floating point movement routines -----
                                ;MOVE RESULT TO FAC.
movfr:  lda resho
        sta facho
        lda resmoh
        sta facmoh
        lda resmo
        sta facmo
        lda reslo               ;MOVE LO AND SGN.
        sta faclo
        jmp normal              ;ALL DONE.
                                ;MOVE MEMORY INTO FAC (UNPACKED).
        .org $DBA2
movfm:  sta index1
        sty index1+1
        ldy #$03+addprc
        lda (index1),y
        sta faclo
        dey
        lda (index1),y
        sta facmo
        dey
        lda (index1),y
        sta facmoh
        dey
        lda (index1),y
        sta facsgn
        ora #$80
        sta facho
        dey
        lda (index1),y
        sta facexp              ;LEAVE SWITCHES SET ON EXP.
        sty facov
        rts
                                ;MOVE NUMBER FROM FAC TO MEMORY.
        .org $DBC7
mov2f:  ldx #tempf2
        .byte $2C
mov1f:  ldx #tempf1
movml:  ldy #$00
        beq movmf               ;ALWAYS BRANCHES.
        .org $DBD0
movvf:  ldx forpnt
        ldy forpnt+1
movmf:  jsr round
        stx index1
        sty index1+1
        ldy #$03+addprc
        lda faclo
        sta (index),y
        dey
        lda facmo
        sta (index),y
        dey
        lda facmoh
        sta (index),y
        dey
        lda facsgn              ;INCLUDE SIGN IN HO.
        ora #$7F
        and facho
        sta (index),y
        dey
        lda facexp
        sta (index),y
        sty facov               ;ZERO IT SINCE ROUNDED.
        rts                     ;[Y]=0.
                                ;MOVE ARG INTO FAC.
        .org $DBFC
movfa:  lda argsgn
movfa1: sta facsgn
        ldx #$04+addprc
movfal: lda argexp-$01,x
        sta facexp-$01,x
        dex
        bne movfal
        stx facov
        rts
                                ;MOVE FAC INTO ARG.
        .org $DC0C
movaf:  jsr round
movef:  ldx #$05+addprc
movafl: lda facexp-$01,x
        sta argexp-$01,x
        dex
        bne movafl
        stx facov               ;ZERO IT SINCE ROUNDED.
movrts: rts
        .org $DC1B
round:  lda facexp              ;ZERO?
        beq movrts              ;YES. DONE ROUNDING.
        asl facov               ;ROUND?
        bcc movrts              ;NO. MSB OFF.
incrnd: jsr incfac              ;YES, ADD ONE TO LSB(FAC).
        bne movrts              ;NO CARRY MEANS DONE.
        jmp rndshf              ;SQUEEZ MSB IN AND RTS.
                                ;NOTE [C]=1 SINCE INCFAC DOESNT TOUCH C.
; ----- Sign, sgn, float, neg, abs -----
                                ;PUT SIGN OF FAC IN ACCA.
        .org $DC2B
sign:   lda facexp
        beq signrt              ;IF NUMBER IS ZERO, SO IS RESULT.
fcsign: lda facsgn
fcomps: rol a
        lda #$FF                ;ASSUME NEGATIVE.
        bcs signrt
        lda #$01                ;GET +1.
signrt: rts
                                ;SGN FUNCTION.
        .org $DC39
sgn:    jsr sign
                                ;FLOAT THE SIGNED INTEGER IN ACCA.
float:  sta facho               ;PUT [ACCA] IN HIGH ORDER.
        lda #$00
        sta facho+$01
        ldx #$88                ;GET THE EXPONENT.
                                ;FLOAT THE SIGNED NUMBER IN FAC.
floats: lda facho
        eor #$FF
        rol a                   ;GET COMP OF SIGN IN CARRY.
floatc: lda #$00                ;ZERO [ACCA] BUT NOT CARRY.
        sta faclo
        sta facmo
floatb: stx facexp
        sta facov
        sta facsgn
        jmp fadflt
                                ;ABSOLUTE VALUE OF FAC.
        .org $DC58
abs:    lsr facsgn
        rts
; ----- Compare two numbers -----
                                ;A=1 IF ARG .LT. FAC.
                                ;A=0 IF ARG=FAC.
                                ;A=-1 IF ARG .GT. FAC.
        .org $DC5B
fcomp:  sta index2
fcompn: sty index2+$01
        ldy #$00
        lda (index2),y          ;HAS ARGEXP.
        iny                     ;BUMP PNTR UP.
        tax                     ;SAVE A IN X AND RESET CODES.
        beq sign
        lda (index2),y
        eor facsgn              ;SIGNS THE SAME.
        bmi fcsign              ;SIGNS DIFFER SO RESULT IS
                                ;SIGN OF FAC AGAIN.
foutcp: cpx facexp
        bne fcompc
        lda (index2),y
        ora #$80
        cmp facho
        bne fcompc
        iny
        lda (index2),y
        cmp facmoh
        bne fcompc
        iny
        lda (index2),y
        cmp facmo
        bne fcompc
        iny
        lda #$7F
        cmp facov
        lda (index2),y
        sbc faclo               ;GET ZERO IF EQUAL.
        beq qintrt
fcompc: lda facsgn
        bcc fcompd
        eor #$FF
fcompd: jmp fcomps              ;A PART OF SIGN SETS ACCA UP.
; ----- Greatest integer function -----
                                ;QUICK GREATEST INTEGER FUNCTION.
                                ;LEAVES INT(FAC) IN FACHO&MO&LO SIGNED.
                                ;ASSUMES FAC .LT. 2^23 = 8388608
        .org $DC9B
qint:   lda facexp
        beq clrfac              ;IF ZERO, GOT IT.
        sec
        sbc #$08*addprc+$98     ;GET NUMBER OF PLACES TO SHIFT.
        bit facsgn
        bpl qishft
        tax
        lda #$FF
        sta bits                ;PUT 377 IN WHEN SHFTR SHIFTS BYTES.
        jsr negfch              ;TRULY NEGATE QUANTITY IN FAC.
        txa
qishft: ldx #fac
        cmp #256-$07
        bpl qint1               ;IF NUMBER OF PLACES .GE. 7
                                ;SHIFT 1 PLACE AT A TIME.
        jsr shiftr              ;START SHIFTING BYTES, THEN BITS.
        sty bits                ;ZERO BITS SINCE ADDER WANTS ZERO.
qintrt: rts
qint1:  tay                     ;PUT COUNT IN COUNTER.
        lda facsgn
        and #$80                ;GET SIGN BIT.
        lsr facho               ;SAVE FIRST SHIFTED BYTE.
        ora facho
        sta facho
        jsr rolshf              ;SHIFT THE REST.
        sty bits                ;ZERO [BITS].
        rts
                                ;GREATEST INTEGER FUNCTION.
        .org $DCCC
int:    lda facexp
        cmp #$08*addprc+$98
        bcs intrts              ;FORGET IT.
        jsr qint
        sty facov               ;CLR OVERFLOW BYTE.
        lda facsgn
        sty facsgn              ;MAKE FAC LOOK POSITIVE.
        eor #$80                ;GET COMPLEMENT OF SIGN IN CARRY.
        rol a
        lda #$08*addprc+$98
        sta facexp
        lda faclo
        sta integr
        jmp fadflt
clrfac: sta facho               ;MAKE IT REALLY ZERO.
        sta facmoh
        sta facmo
        sta faclo
        tay
intrts: rts
; ----- Floating point input routine -----
                                ;NUMBER INPUT IS LEFT IN FAC.
                                ;AT ENTRY [TXTPTR] POINTS TO THE FIRST CHARACTER IN A TEXT BUFFER.
                                ;THE FIRST CHARACTER IS ALSO IN ACCA. FIN PACKS THE DIGITS
                                ;INTO THE FAC AS AN INTEGER AND KEEPS TRACK OF WHERE THE
                                ;DECIMAL POINT IS. [DPTFLG] TELL WHETHER A DP HAS BEEN
                                ;SEEN. [DECCNT] IS THE NUMBER OF DIGITS AFTER THE DP.
                                ;AT THE END [DECCNT] AND THE EXPONENT ARE USED TO
                                ;DETERMINE HOW MANY TIMES TO MULTIPLY OR DIVIDE BY TEN
                                ;TO GET THE CORRECT NUMBER.
        .org $DCF3
fin:    ldy #$00                ;ZERO FACSGN&SGNFLG.
        ldx #$09+addprc         ;ZERO EXP AND HO (AND MOH).
finzlp: sty deccnt,x            ;ZERO MO AND LO.
        dex                     ;ZERO TENEXP AND EXPSGN
        bpl finzlp              ;ZERO DECCNT, DPTFLG.
        bcc findgq              ;FLAGS STILL SET FROM CHRGET.
        cmp #'-'                ;A NEGATIVE SIGN?
        bne qplus               ;NO, TRY PLUS SIGN.
        stx sgnflg              ;IT'S NEGATIVE. (X=377).
        beq finc                ;ALWAYS BRANCHES.
qplus:  cmp #'+'                ;PLUS SIGN?
        bne fin1                ;YES, SKIP IT.
finc:   jsr chrget
findgq: bcc findig
fin1:   cmp #'.'                ;THE DP?
        beq findp               ;NO KIDDING.
        cmp #'E'                ;EXPONENT FOLLOWS.
        bne fine                ;NO.
                                ;HERE TO CHECK FOR SIGN OF EXP.
        jsr chrget              ;YES. GET ANOTHER.
        bcc fnedg1              ;IT IS A DIGIT. (EASIER THAN
                                ;BACKING UP POINTER.)
        cmp #minutk             ;MINUS?
        beq finec1              ;NEGATE.
        cmp #'-'                ;MINUS SIGN?
        beq finec1
        cmp #plustk             ;PLUS?
        beq finec
        cmp #'+'                ;PLUS SIGN?
        beq finec
        bne finec2
finec1: ror expsgn              ;TURN IT ON.
finec:  jsr chrget              ;GET ANOTHER.
fnedg1: bcc finedg              ;IT IS A DIGIT.
finec2: bit expsgn
        bpl fine
        lda #$00
        sec
        sbc tenexp
        jmp fine1
findp:  ror dptflg
        bit dptflg
        bvc finc
fine:   lda tenexp
fine1:  sec
        sbc deccnt              ;GET NUMBER OF PLACES TO SHIFT.
        sta tenexp
        beq finqng              ;NEGATE?
        bpl finmul              ;POSITIVE SO MULTIPLY.
findiv: jsr div10
        inc tenexp              ;DONE?
        bne findiv              ;NO.
        beq finqng              ;YES.
finmul: jsr mul10
        dec tenexp              ;DONE?
        bne finmul              ;NO
finqng: lda sgnflg
        bmi negxqs              ;IF POSITIVE, RETURN.
        rts
negxqs: jmp negop               ;OTHERWISE, NEGATE AND RETURN.
findig: pha
        bit dptflg
        bpl findg1
        inc deccnt
findg1: jsr mul10
        pla                     ;GET IT BACK.
        sec
        sbc #'0'
        jsr finlog              ;ADD IT IN.
        jmp finc
        .org $DD7E
finlog: pha
        jsr movaf               ;SAVE FAC FOR LATER.
        pla
        jsr float               ;FLOAT THE VALUE IN ACCA.
        lda argsgn
        eor facsgn
        sta arisgn              ;RESULTANT SIGN.
        ldx facexp              ;SET SIGNS ON THING TO ADD.
        jmp faddt               ;ADD TOGETHER AND RETURN.
                                ;HERE PACK IN THE NEXT DIGIT OF THE EXPONENT.
                                ;MULTIPLY THE OLD EXP BY 10 AND ADD IN THE NEXT
                                ;DIGIT. NOTE: EXP OVERFLOW IS NOT CHECKED FOR.
finedg: lda tenexp              ;GET EXP SO FAR.
        cmp #$0A                ;WILL RESULT BE .GE. 100?
        bcc mlex10
        lda #$64                ;GET 100.
        bit expsgn
        bmi mlexmi              ;IF NEG EXP, NO CHK FOR OVERR.
        jmp overr
mlex10: asl a                   ;MULT BY 2 TWICE
        asl a
        clc                     ;POSSIBLE SHIFT OUT OF HIGH.
        adc tenexp              ;LIKE MULTIPLYING BY FIVE.
        asl a                   ;AND NOW BY TEN.
        clc
        ldy #$00
        adc (txtptr),y
        sec
        sbc #'0'
mlexmi: sta tenexp              ;SAVE RESULT.
        jmp finec
; ----- Floating point output routine -----
nz0999: .byte $9B               ; 99999999.9499
        .byte $3E
        .byte $BC
        .byte $1F
        .byte $FD
nz9999: .byte $9E               ; 999999999.499
        .byte $6E
        .byte $6B
        .byte $27
        .byte $FD
nzmil:  .byte $9E               ; 10^9
        .byte $6E
        .byte $6B
        .byte $28
        .byte $00
                                ;ENTRY TO LINPRT.
        .org $DDC2
inprt:  lda #<intxt
        ldy #>intxt
        jsr strou2
        lda curlin+$01
        ldx curlin
linprt: sta facho
        stx facho+1
        ldx #$90                ;EXPONENT OF 16.
        sec                     ;NUMBER IS POSITIVE.
        jsr floatc
        jsr foutc               ;(Y’S 0: NO SPACE FIRST.)
strou2: jmp strout              ;PRINT AND RETURN.
        .org $DDDD
fout:   ldy #$01
foutc:  lda #' '                ;PRINT SPACE IF POSITIVE.
        bit facsgn
        bpl fout1
        lda #'-'
fout1:  sta fbuffr-$01,y        ;STORE THE CHARACTER.
        sta facsgn              ;MAKE FAC POS FOR QINT.
        sty fbufpt              ;SAVE FOR LATER.
        iny
        lda #'0'                ;GET ZERO TO TYPE IF FAC=0.
        ldx facexp
        bne *+5
        jmp fout19
        lda #$00
        cpx #$80                ;IS NUMBER .LT. 1.0 ?
        beq fout37              ;NO.
        bcs fout7
fout37: lda #<nzmil             ;MULTIPLY BY 10^6.
        ldy #>nzmil
        jsr fmult
        lda #256-$03*addprc-$06
fout7:  sta deccnt              ;SAVE COUNT OR ZERO IT.
fout4:  lda #<nz9999
        ldy #>nz9999
        jsr fcomp               ;IS NUMBER .GT. 999999.499 ?
                                ;OR 999999999.499?
        beq bigges
        bpl fout9               ;YES. MAKE IT SMALLER.
fout3:  lda #<nz0999
        ldy #>nz0999
        jsr fcomp               ;IS NUMBER .GT. 99999.9499 ?
; OR 99999999.9499?
        beq fout38
        bpl fout5               ;YES. DONE MULTIPLYING.
fout38: jsr mul10               ;MAKE IT BIGGER.
        dec deccnt
        bne fout3               ;SEE IF THAT DOES IT.
                                ;THIS ALWAYS GOES.
fout9:  jsr div10               ;MAKE IT SMALLER.
        inc deccnt
        bne fout4               ;SEE IF THAT DOES IT.
                                ;THIS ALWAYS GOES.
fout5:  jsr faddh               ;ADD A HALF TO ROUND UP.
bigges: jsr qint
        ldx #$01                ;DECIMAL POINT COUNT.
        lda deccnt
        clc
        adc #$03*addprc+$07     ;SHOULD NUMBER BE PRINTED IN E NOTATION?
                                ;IE, IS NUMBER .LT. .01 ?
        bmi foutpi              ;YES.
        cmp #$03*addprc+$08     ;IS IT .GT. 999999 (999999999)?
        bcs fout6               ;YES. USE E NOTATION.
        adc #$FF                ;NUMBER OF PLACES BEFORE DECIMAL POINT.
        tax                     ;PUT INTO ACCX.
        lda #$02                ;NO E NOTATION.
foutpi: sec
fout6:  sbc #$02                ;EFFECTIVELY ADD 5 TO ORIG EXP.
        sta tenexp              ;THAT IS THE EXPONENT TO PRINT.
        stx deccnt              ;NUMBER OF DECIMAL PLACES.
        txa
        beq fout39
        bpl fout8               ;SOME PLACES BEFORE DEC PNT.
fout39: ldy fbufpt              ;GET POINTER TO OUTPUT.
        lda #'.'                ;PUT IN "."
        iny
        sta fbuffr-$01,y
        txa
        beq fout16
        lda #'0'                ;GET THE ENSUING ZERO.
        iny
        sta fbuffr-$01,y
fout16: sty fbufpt              ;SAVE FOR LATER.
fout8:  ldy #$00
foutim: ldx #$80                ;FIRST PASS THRU, ACCX HAS MSB SET.
fout2:  lda faclo
        clc
        adc foutbl+$02+addprc,y
        sta faclo
        lda facmo
        adc foutbl+$01+addprc,y
        sta facmo
        lda facmoh
        adc foutbl+$01,y
        sta facmoh
        lda facho
        adc foutbl,y
        sta facho
        inx                     ;IT WAS DONE YET ANOTHER TIME.
        bcs fout41
        bpl fout2
        bmi fout40
fout41: bmi fout2
fout40: txa
        bcc foutyp              ;CAN USE ACCA AS IS.
        eor #$FF                ;FIND 11.-[A].
        adc #$0A                ;C IS STILL ON TO COMPLETE NEGATION.
                                ;AND WILL ALWAYS BE ON AFTER.
foutyp: adc #'0'-$01            ;GET A CHARACTER TO PRINT.
        iny
        iny
        iny
        iny
                                ;BUMP POINTER UP.
        sty fdecpt
        ldy fbufpt
        iny                     ;POINT TO PLACE TO STORE OUTPUT.
        tax
        and #$7F                ;GET RID OF MSB.
        sta fbuffr-$01,y
        dec deccnt
        bne stxbuf              ;NOT TIME FOR DP YET.
        lda #'.'
        iny
        sta fbuffr-$01,y        ;STORE DP.
stxbuf: sty fbufpt              ;STORE PNTR FOR LATER.
        ldy fdecpt
foutcm: txa                     ;COMPLEMENT ACCX
        eor #$FF                ;COMPLEMENT ACCA.
        and #$80                ;SAVE ONLY MSB.
        tax
        cpy #fdcend-foutbl
        beq fouldy
        cpy #timend-foutbl
        bne fout2               ;CONTINUE WITH OUTPUT.
fouldy: ldy fbufpt              ;GET BACK OUTPUT PNTR.
fout11: lda fbuffr-$01,y        ;REMOVE TRAILING ZEROES.
        dey
        cmp #'0'
        beq fout11
        cmp #'.'
        beq fout12              ;RUN INTO DP. STOP.
        iny                     ;SOMETHING ELSE. SAVE IT.
fout12: lda #'+'
        ldx tenexp
        beq fout17              ;NO EXPONENT TO OUTPUT.
        bpl fout14
        lda #$00
        sec
        sbc tenexp
        tax
        lda #'-'                ;EXPONENT IS NEGATIVE.
fout14: sta fbuffr-$01+$02,y    ;STORE SIGN OF EXP
        lda #'E'
        sta fbuffr-$01+$01,y    ;STORE THE "E" CHARACTER.
        txa
        ldx #'0'-$01
        sec
fout15: inx                     ;MOVE CLOSER TO OUTPUT VALUE.
        sbc #$0A                ;SUBTRACT 10.
        bcs fout15              ;NOT NEGATIVE YET.
        adc #'0'+$0A            ;GET SECOND OUTPUT CHARACTER.
        sta fbuffr-$01+$04,y    ;STORE HIGH DIGIT.
        txa
        sta fbuffr-$01+$03,y    ;STORE	LOW DIGIT.
        lda #$00                ;PUT IN TERMINATOR.
        sta fbuffr-$01+$05,y
        beq fout20              ;RETURN. (ALWAYS BRANCHES).
fout19: sta fbuffr-$01,y        ;STORE THE CHARACTER.
fout17: lda #$00                ;A TERMINATOR.
        sta fbuffr-$01+$01,y
fout20: lda #<fbuffr
        ldy #>fbuffr
fpwrrt: rts                     ;ALL DONE.
        .org $DF11
fhalf:  .byte $80               ;1/2
        .byte $00
zero:   .byte $00
        .byte $00
        .byte $00
                                ;POWER OF TEN TABLE
foutbl: .byte $FA               ;-100,000,000
        .byte $0A
        .byte $1F
        .byte $00
        .byte $00               ;10,000,000
        .byte $98
        .byte $96
        .byte $80
        .byte $FF               ;-1,000,000
        .byte $F0
        .byte $BD
        .byte $C0
        .byte $00               ;100,000
        .byte $01
        .byte $86
        .byte $A0
        .byte $FF               ;-10,000
        .byte $FF
        .byte $D8
        .byte $F0
        .byte $00               ;1000
        .byte $00
        .byte $03
        .byte $E8
        .byte $FF               ;-100
        .byte $FF
        .byte $FF
        .byte $9C
        .byte $00               ;10
        .byte $00
        .byte $00
        .byte $0A
        .byte $FF               ;-1
        .byte $FF
        .byte $FF
        .byte $FF
fdcend:
        .byte $FF               ; -2160000 FOR TIME CONVERTER.
        .byte $DF
        .byte $0A
        .byte $80
        .byte $00               ; 216000
        .byte $03
        .byte $4B
        .byte $C0
        .byte $FF               ; -36000
        .byte $FF
        .byte $73
        .byte $60
        .byte $00               ; 3600
        .byte $00
        .byte $0E
        .byte $10
        .byte $FF               ; -600
        .byte $FF
        .byte $FD
        .byte $A8
        .byte $00               ; 60
        .byte $00
        .byte $00
        .byte $3C
timend:
; ----- Exponentiation and square root function -----
                                ;SQUARE ROOT FUNCTION --- SQR(A)
                                ;USE SQR(X)=X^.5
fre:    lda valtyp
        beq nofref
        jsr frefac
nofref: jsr garba2
        sec
        lda fretop              ;WE WANT
        sbc strend              ;[FRETOP]-[STREND].
        tay
        lda fretop+1
        sbc strend+1
        jmp givayf
        .org $DF71
sqr:    jsr movaf               ;MOVE FAC INTO ARG.
        lda #<fhalf
        ldy #>fhalf
        jsr movfm               ;PUT MEMORY INTO FAC.
                                ;LAST THING FETCHED IS FACEXP. INTO ACCX.
;	JMP	FPWRT		;FALL INTO FPWRT.
                                ;EXPONENTIATION ---  X^Y.
                                ;N.B.  0^0=1
                                ;FIRST CHECK IF Y=0. IF SO, THE RESULT IS 1.
                                ;NEXT CHECK IF X=0. IF SO THE RESULT IS 0.
                                ;THEN CHECK IF X.GT.0. IF NOT CHECK THAT Y IS AN INTEGER.
                                ;IF SO, NEGATE X, SO THAT LOG DOESN'T GIVE FCERR.
                                ;IF X IS NEGATIVE AND Y IS ODD, NEGATE THE RESULT
                                ;RETURNED BY EXP.
                                ;TO COMPUTE THE RESULT USE X^Y=EXP((Y*LOG(X)).
        .org $DF7B
fpwrt:  beq exp                 ;IF FAC=0, JUST EXPONENTIATE THAT.
        lda argexp              ;IS X=0?
        bne fpwrt1
        jmp zerof1              ;ZERO FAC.
fpwrt1: ldx #<tempf3            ;SAVE FOR LATER IN A TEMP.
        ldy #>tempf3
        jsr movmf
                                ;Y=0 ALREADY. GOOD IN CASE NO ONE CALLS INT.
        lda argsgn
        bpl fpwr1               ;NO PROBLEMS IF X.GT.0.
        jsr int                 ;INTEGERIZE THE FAC.
        lda #<tempf3            ;GET ADDR OF COMPERAND.
        ldy #>tempf3
        jsr fcomp               ;EQUAL?
        bne fpwr1               ;LEAVE X NEG. LOG WILL BLOW HIM OUT.
                                ;A=-1 AND Y IS IRRELEVANT.
        tya                     ;NEGATE X. MAKE POSITIVE.
        ldy integr              ;GET EVENNESS.
fpwr1:  jsr movfa1              ;ALTERNATE ENTRY POINT.
        tya
        pha                     ;SAVE EVENNESS FOR LATER.
        jsr log                 ;FIND LOG.
        lda #<tempf3            ;MULTIPLY FAC TIMES LOG(X).
        ldy #>tempf3
        jsr fmult
        jsr exp                 ;EXPONENTIATE THE FAC.
        pla
        lsr a                   ;IS IT EVEN?
        bcc negrts              ;YES. OR X.GT.0.
                                ;NEGATE THE NUMBER IN FAC.
        .org $DFB4
negop:  lda facexp
        beq negrts
        lda facsgn
        eor #$FF
        sta facsgn
negrts: rts
; ----- Exponentiation function -----
                                ;FIRST SAVE THE ORIGINAL ARGUMENT AND MULTIPLY THE FAC BY
                                ;LOG2(E). THE RESULT IS USED TO DETERMINE IF OVERFLOW
                                ;WILL OCCUR SINCE EXP(X)=2^(X*LOG2(E)) WHERE
                                ;LOG2(E)=LOG(E) BASE 2. THEN SAVE THE INTEGER PART OF
                                ;THIS TO SCALE THE ANSWER AT THE END. SINCE
;2^Y=2^INT(Y)*2^(Y-INT(Y)) AND 2^INT(Y) IS EASY TO COMPUTE.
                                ;NOW COMPUTE 2^(X*LOG2(E)-INT(X*LOG2(E)) BY
                                ;P(LN(2)*(INT(X*LOG2(E))+1)-X) WHERE P IS AN APPROXIMATION
                                ;POLYNOMIAL. THE RESULT IS THEN SCALED BY THE POWER OF 2
                                ;PREVIOUSLY SAVED.
logeb2: .byte $81               ;LOG(E) BASE 2.
        .byte $38
        .byte $AA
        .byte $3B
        .byte $29
expcon: .byte $07               ;DEGREE-1
        .byte $71               ; .000021498763697
        .byte $34
        .byte $58
        .byte $3E
        .byte $56
        .byte $74               ; .00014352314036
        .byte $16
        .byte $7E
        .byte $B3
        .byte $1B
        .byte $77               ; .0013422634824
        .byte $2F
        .byte $EE
        .byte $E3
        .byte $85
        .byte $7A               ; .0096140170119
        .byte $1D
        .byte $84
        .byte $1C
        .byte $2A
        .byte $7C               ; .055505126860
        .byte $63
        .byte $59
        .byte $58
        .byte $0A
        .byte $7E               ; .24022638462
        .byte $75
        .byte $FD
        .byte $E7
        .byte $C6
        .byte $80               ; .69314718608
        .byte $31
        .byte $72
        .byte $18
        .byte $10
        .byte $81               ; 1.0
        .byte $00
        .byte $00
        .byte $00
        .byte $00
        .org $DFED
exp:
        lda #<logeb2            ;MULTIPLY BY LOG(E) BASE 2.
        ldy #>logeb2
        jsr fmult
        lda facov
        adc #$50
        bcc stold
        jsr incrnd
stold:  sta oldov               ;(the rest of BASIC is at the start of the KERNAL’s ROM)
        jsr movef               ;TO SAVE IN ARG WITHOUT ROUND.
        lda facexp
        cmp #$88                ;IF ABS(FAC) .GE. 128, TOO BIG.
        bcc exp1
gomldv: jsr mldvex              ;OVERFLOW OR OVERFLOW.
exp1:   jsr int
        lda integr              ;GET LOW PART.
        clc
        adc #$81
        beq gomldv              ;OVERFLOW OR OVERFLOW !!
        sec
        sbc #$01                ;SUBTRACT 1.
        pha                     ;SAVE A WHILE.
        ldx #$04+addprc         ;PREP TO SWAP FAC AND ARG.
swaplp: lda argexp,x
        ldy facexp,x
        sta facexp,x
        sty argexp,x
        dex
        bpl swaplp
        lda oldov
        sta facov
        jsr fsubt
        jsr negop               ;NEGATE FAC.
        lda #<expcon
        ldy #>expcon
        jsr poly
        lda #0                  ;MULTIPLY BY POSITIVE 1.0.
        sta arisgn
        pla                     ;GET SCALE FACTOR.
        jsr mldexp              ;MODIFY FACEXP AND CHECK FOR OVERFLOW.
        rts                     ;HAS TO DO JSR DUE TO PULAS IN MULDIV.
; ----- Polynomial evaluator and the random number generator -----
                                ;EVALUATE P(X^2)*X
                                ;POINTER TO DEGREE IS IN [Y,A].
                                ;THE CONSTANTS FOLLOW THE DEGREE.
                                ;FOR X=FAC, COMPUTE:
; C0*X+C1*X^3+C2*X^5+C3*X^7+...+C(N)*X^(2*N+1)
        .org $E040
polyx:  sta polypt              ;RETAIN POLYNOMIAL POINTER FOR LATER.
        sty polypt+1
        jsr mov1f               ;SAVE FAC IN FACTMP.
        lda #tempf1
        jsr fmult               ;COMPUTE X^2.
        jsr poly1               ;COMPUTE P(X^2).
        lda #<tempf1
        ldy #>tempf1
        jmp fmult               ;MULTIPLY BY FAC AGAIN.
                                ;POLYNOMIAL EVALUATOR.
                                ;POINTER TO DEGREE IS IN [Y,A].
                                ;COMPUTE:
; C0+C1*X+C2*X^2+C3*X^3+C4*X^4+...+C(N-1)*X^(N-1)+C(N)*X^N.
poly:   sta polypt
        sty polypt+1
poly1:  jsr mov2f               ;SAVE FAC.
        lda (polypt),y
        sta degree
        ldy polypt
        iny
        tya
        bne poly3
        inc polypt+$01
poly3:  sta polypt
        ldy polypt+$01
poly2:  jsr fmult
        lda polypt              ;GET CURRENT POINTER.
        ldy polypt+1
        clc
        adc #$04+addprc
        bcc poly4
        iny
poly4:  sta polypt
        sty polypt+1
        jsr fadd                ;ADD IN CONSTANT.
        lda #<tempf2            ;MULTIPLY THE ORIGINAL FAC.
        ldy #>tempf2
        dec degree              ;DONE?
        bne poly2
randrt: rts                     ;YES.
                                ;PSUEDO-RANDOM NUMBER GENERATOR.
                                ;IF ARG=0, THE LAST RANDOM NUMBER GENERATED IS RETURNED.
                                ;IF ARG .LT. 0, A NEW SEQUENCE OF RANDOM NUMBERS IS
                                ;STARTED USING THE ARGUMENT.
;   TO FORM THE NEXT RANDOM NUMBER IN THE SEQUENCE,
                                ;MULTIPLY THE PREVIOUS RANDOM NUMBER BY A RANDOM CONSTANT
                                ;AND ADD IN ANOTHER RANDOM CONSTANT. THE THEN HO
                                ;AND LO BYTES ARE SWITCHED, THE EXPONENT IS PUT WHERE
                                ;IT WILL BE SHIFTED IN BY NORMAL, AND THE EXPONENT IN THE FAC
                                ;IS SET TO 200 SO THE RESULT WILL BE LESS THAN 1. THIS
                                ;IS THEN NORMALIZED AND SAVED FOR THE NEXT TIME.
                                ;THE HO AND LOW BYTES WERE SWITCHED SO THERE WILL BE A
                                ;RANDOM CHANCE OF GETTING A NUMBER LESS THAN OR GREATER
                                ;THAN .5 .
rmulzc: .byte $98
        .byte $35
        .byte $44
        .byte $7A
raddzc: .byte $68
        .byte $28
        .byte $B1
        .byte $46
        .org $E094
rnd:    jsr sign                ;GET SIGN INTO ACCX.
                                ;GET INTO ACCX, SINCE "MOVFM" USES ACCX.
        bmi rnd1                ;START NEW SEQUENCE IF NEGATIVE.
        bne qsetnr
                                ;TIMERS ARE AT 9044(L0),45(HI),48(LO),49(HI) HEX.
                                ;FIRST TWO ARE ALWAYS FREE RUNNING.
                                ;SECOND PAIR IS NOT. LO IS FREER THAN HI THEN.
                                ;SO ORDER IN FAC IS 44,48,45,49.
        jsr iobase              ;VIA 1’s timers
        stx index
        sty index+1
        ldy #4
        lda (index),y
        sta facho
        iny
        lda (index),y
        sta facmo
        iny
        lda (index),y
        sta facmoh
        iny
        lda (index),y
        sta faclo
        jmp strnex
qsetnr: lda #<rndx              ;GET LAST ONE INTO FAC.
        ldy #>rndx
        jsr movfm
                                ;RESTORE LAST ONE.
        lda #<rmulzc            ;MULTIPLY BY RANDOM CONSTANT.
        ldy #>rmulzc
        jsr fmult
        lda #<raddzc
        ldy #>raddzc
        jsr fadd                ;ADD RANDOM CONSTANT.
rnd1:   ldx faclo
        lda facho
        sta faclo
        stx facho               ;REVERSE HO AND LO.
        ldx facmoh
        lda facmo
        sta facmoh
        stx facmo
strnex: lda #0                  ;MAKE NUMBER POSITIVE.
        sta facsgn
        lda facexp              ;PUT EXP WHERE IT WILL
        sta facov               ;BE SHIFTED IN BY NORMAL.
        lda #$80
        sta facexp              ;MAKE RESULT BETWEEN 0 AND 1.
        jsr normal              ;NORMALIZE.
        ldx #<rndx
        ldy #>rndx
gmovmf: jmp movmf               ;PUT NEW ONE INTO MEMORY.
; ----- The KERNAL, for BASIC: files, SYS, and turning its errors into ours -----

; A is the KERNAL’s error, 0 for STOP, or $F0 when RS-232 has moved the top of memory.
        .org $E0F6
bioerr: cmp #$F0
        bne bioer1
        stx memsiz
        sty memsiz+1
        jmp clearc
bioer1: tax
        bne *+4
        ldx #errbrk
        jmp error

bchout: jsr chrout
        bcs bioerr
        rts
bchin:  jsr chrin
        bcs bioerr
        rts
bchko:  jsr bchko1              ;(X has to come back)
        bcs bioerr
        rts
bchki:  jsr bchki1
        bcs bioerr
        rts
bgetin: jsr getin
        bcs bioerr
        rts

; SYS, with the registers from 780 to 783, and back there after.
        .org $E127
sys:    jsr frmnum
        jsr getadr
        lda #>(sysret-1)
        pha
        lda #<(sysret-1)
        pha
        lda sareg+3
        pha
        lda sareg
        ldx sareg+1
        ldy sareg+2
        plp
        jmp (linnum)
sysret: php
        sta sareg
        stx sareg+1
        sty sareg+2
        pla
        sta sareg+3
        rts

savet:  jsr slpara
        ldx vartab
        ldy vartab+1
        lda #txttab
        jsr saveit2
        bcs bioer2
        rts
bioer2: jmp bioerr

verfyt: lda #1
        .byte $2C
loadt:  lda #0
        sta verck
        jsr slpara
        lda verck
        ldx txttab
        ldy txttab+1
        jsr loadit
        bcs bioer2
        lda verck
        beq loaded
        jsr readst
        ldx #errvfy
        and #$10
        bne loader
        lda txtptr+1
        cmp #>buf
        bne verok
        lda #<okmsg
        ldy #>okmsg
        jmp strout
verok:  rts
loader: jmp error
loaded: jsr readst
        and #$BF
        beq loadok
        ldx #errlod
        bne loader
loadok: lda txtptr+1
        cmp #>buf
        bne chain
        stx vartab
        sty vartab+1
        lda #<reddy
        ldy #>reddy
        jsr strout
        jmp fini
; A program that loads another runs it, and keeps its variables.
chain:  jsr stxtpt
        jsr lnkprg
        jmp fload

opent:  jsr paoc
        jsr open
        bcs bioer2
        rts
closet: jsr paoc
        lda andmsk
        jsr close
        bcs bioer2
        rts

; The name, device and command of LOAD, SAVE and VERIFY.
slpara: lda #0
        jsr setnam
        ldx #1
        ldy #0
        jsr setlfs
        jsr chrgot
        beq slrts
        jsr doname
        jsr chrgot
        beq slrts
        jsr combyt
        ldy #0
        stx andmsk
        jsr setlfs
        jsr chrgot
        beq slrts
        jsr combyt
        txa
        tay
        ldx andmsk
        jmp setlfs
; The file, device, command and name of OPEN and CLOSE.
paoc:   lda #0
        jsr setnam
        jsr chrgot
        bne *+5
        jmp snerr
        jsr getbyt
        stx andmsk
        txa
        ldx #1
        ldy #0
        jsr setlfs
        jsr chrgot
        beq slrts
        jsr combyt
        stx eormsk
        ldy #0
        lda andmsk
        cpx #3
        bcc *+3
        dey
        jsr setlfs
        jsr chrgot
        beq slrts
        jsr combyt
        txa
        tay
        ldx eormsk
        lda andmsk
        jsr setlfs
        jsr chrgot
        beq slrts
        jsr chkcom
doname: jsr frmevl
        jsr frestr
        ldx index
        ldy index+1
        jmp setnam
slrts:  rts

; ----- Sine, cosine and tangent functions -----
                                ;COSINE FUNCTION.
                                ;USE COS(X)=SIN(X+PI/2)
        .org $E261
cos:    lda #<pi2               ;PNTR TO PI/2.
        ldy #>pi2
        jsr fadd                ;ADD IT IN.
                                ;FALL INTO SIN.
                                ;SINE FUNCTION.
                                ;USE IDENTITIES TO GET FAC IN QUADRANTS I OR IV.
                                ;THE FAC IS DIVIDED BY 2*PI AND THE INTEGER PART IS IGNORED
                                ;BECAUSE SIN(X+2*PI)=SIN(X). THEN THE ARGUMENT CAN BE COMPARED
                                ;WITH PI/2 BY COMPARING THE RESULT OF THE DIVISION
                                ;WITH PI/2/(2*PI)=1/4.
                                ;IDENTITIES ARE THEN USED TO GET THE RESULT IN QUADRANTS
                                ;I OR IV. AN APPROXIMATION POLYNOMIAL IS THEN USED TO
                                ;COMPUTE SIN(X).
sin:    jsr movaf
        lda #<twopi             ;GET PNTR TO DIVISOR.
        ldy #>twopi
        ldx argsgn              ;GET SIGN OF RESULT.
        jsr fdivf
        jsr movaf               ;GET RESULT INTO ARG.
        jsr int                 ;INTEGERIZE FAC.
        lda #0                  ;ALWAYS HAVE THE SAME SIGN.
        sta arisgn
        jsr fsubt               ;KEEP ONLY THE FRACTIONAL PART.
        lda #<fr4               ;GET PNTR TO 1/4.
        ldy #>fr4
        jsr fsub                ;COMPUTE 1/4-FAC.
        lda facsgn              ;SAVE SIGN FOR LATER.
        pha
        bpl sin1                ;FIRST QUADRANT.
        jsr faddh               ;ADD 1/2 TO FAC.
        lda facsgn              ;SIGN IS NEGATIVE?
        bmi sin2
        lda tansgn              ;QUADRANTS II AND III COME HERE.
        eor #$FF
        sta tansgn
sin1:   jsr negop               ;IF POSITIVE, NEGATE IT.
sin2:   lda #<fr4               ;POINTER TO 1/4.
        ldy #>fr4
        jsr fadd                ;ADD IT IN.
        pla                     ;GET ORIGINAL QUADRANT.
        bpl sin3
        jsr negop               ;IF NEGATIVE, NEGATE RESULT.
sin3:   lda #<sincon
        ldy #>sincon
gpolyx: jmp polyx               ;DO APPROXIMATION POLYNOMIAL.
                                ;TANGENT FUNCTION.
tan:    jsr mov1f               ;MOVE FAC INTO TEMPORARY.
        lda #0                  ;REMEMBER WHETHER TO NEGATE.
        sta tansgn
        jsr sin                 ;COMPUTE THE SIN.
        ldx #<tempf3
        ldy #>tempf3
        jsr gmovmf              ;PUT SIGN INTO OTHER TEMP.
        lda #<tempf1
        ldy #>tempf1
        jsr movfm               ;PUT THIS MEMORY LOC INTO FAC.
        lda #0                  ;START OFF POSITIVE.
        sta facsgn
        lda tansgn
        jsr cosc                ;COMPUTE COSINE.
        lda #<tempf3            ;ADDRESS OF SINE VALUE.
        ldy #>tempf3
gfdiv:  jmp fdiv                ;DIVIDE SINE BY COSINE AND RETURN.
cosc:   pha
        jmp sin1
pi2:    .byte $81               ;PI/2
        .byte $49
        .byte $0F
        .byte $DB-addprc
        .byte $A2
twopi:  .byte $83               ;2*PI.
        .byte $49
        .byte $0F
        .byte $DB-addprc
        .byte $A2
fr4:    .byte $7F               ;1/4
        .byte $00
        .byte $00
        .byte $00
        .byte $00
sincon: .byte $05               ;DEGREE-1.
        .byte $84               ; -14.381383816
        .byte $E6
        .byte $1A
        .byte $2D
        .byte $1B
        .byte $86               ; 42.07777095
        .byte $28
        .byte $07
        .byte $FB
        .byte $F8
        .byte $87               ; -76.704133676
        .byte $99
        .byte $68
        .byte $89
        .byte $01
        .byte $87               ; 81.605223690
        .byte $23
        .byte $35
        .byte $DF
        .byte $E1
        .byte $86               ; -41.34170209
        .byte $A5
        .byte $5D
        .byte $E7
        .byte $28
        .byte $83               ; 6.2831853070
        .byte $49
        .byte $0F
        .byte $DA
        .byte $A2
; ----- Arctangent function -----
                                ;USE IDENTITIES TO GET ARG BETWEEN 0 AND 1 AND THEN USE AN
                                ;APPROXIMATION POLYNOMIAL TO COMPUTE ARCTAN(X).
        .org $E30B
atn:    lda facsgn              ;WHAT IS SIGN?
        pha                     ;(MEANWHILE SAVE FOR LATER.)
        bpl atn1
        jsr negop               ;IF NEGATIVE, NEGATE FAC.
                                ;USE ARCTAN(X)=-ARCTAN(-X) .
atn1:   lda facexp
        pha                     ;SAVE THIS TOO FOR LATER.
        cmp #$81                ;SEE IF FAC .GE. 1.0 .
        bcc atn2                ;IT IS LESS THAN 1.
        lda #<fone              ;GET PNTR TO 1.0 .
        ldy #>fone
        jsr fdiv                ;COMPUTE RECIPROCAL.
                                ;USE ARCTAN(X)=PI/2-ARCTAN(1/X) .
atn2:   lda #<atncon            ;PNTR TO ARCTAN CONSTANTS.
        ldy #>atncon
        jsr polyx
        pla
        cmp #$81                ;WAS ORIGINAL ARGUMENT .LT. 1 ?
        bcc atn3                ;YES.
        lda #<pi2
        ldy #>pi2
        jsr fsub                ;SUBTRACT ARCTAGN FROM PI/2.
atn3:   pla                     ;WAS ORIGINAL ARGUMENT POSITIVE?
        bpl atn4                ;YES.
        jmp negop               ;IF NEGATIVE, NEGATE RESULT.
atn4:   rts                     ;ALL DONE.
atncon: .byte $0B               ;DEGREE-1.
        .byte $76               ; -.0006847939119
        .byte $B3
        .byte $83
        .byte $BD
        .byte $D3
        .byte $79               ; .004850942156
        .byte $1E
        .byte $F4
        .byte $A6
        .byte $F5
        .byte $7B               ; -.01611170184
        .byte $83
        .byte $FC
        .byte $B0
        .byte $10
        .byte $7C               ; .03420963805
        .byte $0C
        .byte $1F
        .byte $67
        .byte $CA
        .byte $7C               ; -.05427913276
        .byte $DE
        .byte $53
        .byte $CB
        .byte $C1
        .byte $7D               ; .07245719654
        .byte $14
        .byte $64
        .byte $70
        .byte $4C
        .byte $7D               ; -.08980239538
        .byte $B7
        .byte $EA
        .byte $51
        .byte $7A
        .byte $7D               ; .1109324134
        .byte $63
        .byte $30
        .byte $88
        .byte $7E
        .byte $7E               ; -.1428398077
        .byte $92
        .byte $44
        .byte $99
        .byte $3A
        .byte $7E               ; .1999991205
        .byte $4C
        .byte $CC
        .byte $91
        .byte $C7
        .byte $7F               ; -.3333333157
        .byte $AA
        .byte $AA
        .byte $AA
        .byte $13
        .byte $81               ; 1.0
        .byte $00
        .byte $00
        .byte $00
        .byte $00
; ----- System initialization code -----
; THIS INITIALIZES THE BASIC INTERPRETER FOR THE M6502 AND SHOULD BE
; LOCATED WHERE IT WILL BE WIPED OUT IN RAM IF CODE IS ALL IN RAM.
                                ;SO ZEROING AT TXTTAB DOESN'T PREVENT
                                ;RESTARTING INIT
        .org $E378
init:   jsr initv
        jsr initcz
        jsr initms
        ldx #<stkend
        txs
        jmp ready

        .org $E387
initat: inc chrget+7            ;INCREMENT THE WHOLE TXTPTR.
        bne chzgot
        inc chrget+8
chzgot: lda 60000               ;A LOAD WITH AN EXT ADDR.
        cmp #':'                ;IS IT A ":"?
        bcs chzrts              ;IT IS .GE. ":"
        cmp #' '                ;SKIP SPACES.
        beq initat
        sec
        sbc #'0'                ;ALL CHARS .GT. "9" HAVE RET'D SO
        sec
        sbc #256-'0'            ;SEE IF NUMERIC.
                                ;TURN CARRY ON IF NUMERIC.
                                ;ALSO, SETZ IF NULL.
chzrts: rts                     ;RETURN TO CALLER.
        .byte 128               ;LOADED OR FROM ROM.
        .byte 79                ;THE INITIAL RANDOM NUMBER.
        .byte 199
        .byte 82
        .byte 88

        .org $E3A4
initcz: lda #76                 ;JMP INSTRUCTION.
        sta jmper
        sta usrpok
        lda #<fcerr
        ldy #>fcerr
        sta usrpok+1
        sty usrpok+2
        lda #<givayf
        ldy #>givayf
        sta adray2
        sty adray2+1
        lda #<ayint
        ldy #>ayint
        sta adray1
        sty adray1+1
        ldx #rndx+4-chrget
movchg: lda initat,x
        sta chrget,x            ;MOVE TO RAM.
        dex
        bpl movchg
        lda #strsiz
        sta four6
        lda #0                  ;SET CONST IN RAM.
        sta bits
        sta channl
        sta lastpt+1
        ldx #1
        stx buf-3               ;SET PRE-BUF BYTES NON-ZERO FOR CHEAD
        stx buf-4
        ldx #tempst
        stx temppt              ;SET UP STRING TEMPORARIES.
        sec
        jsr membot
        stx txttab
        sty txttab+1
        sec
        jsr memtop
        stx memsiz              ;THIS IS THE SIZE OF MEMORY.
        sty memsiz+1
        stx fretop              ;TOP OF STRINGS TOO.
        sty fretop+1
        ldy #0
        tya
        sta (txttab),y          ;SET UP TEXT TABLE.
        inc txttab
        bne *+4
        inc txttab+1
        rts

        .org $E404
initms: lda txttab              ;PREPARE TO USE "REASON".
        ldy txttab+1
        jsr reason
        lda #<fremes
        ldy #>fremes
        jsr strout
        lda memsiz              ;COMPUTE [MEMSIZ]-[VARTAB].
        sec
        sbc txttab
        tax
        lda memsiz+1
        sbc txttab+1
        jsr linprt              ;TYPE THIS VALUE.
        lda #<words
        ldy #>words
        jsr strout
        jmp scrtch              ;SET UP EVERYTHING ELSE.

        .org $E44F
bvtrs: .word error1,main0,crnch1,qplop1,gone1,eval9

        .org $E45B
initv:  ldx #11
initv1: lda bvtrs,x
        sta ierror,x
        dex
        bpl initv1
        rts

        .org $E467
warm:   jsr clrchn              ;STOP and RESTORE
        lda #0
        sta channl
        jsr stkini
        cli
        jmp ready

bchko1: txa
        pha
        jsr chkout
bchko3: bcs bchko2
        pla
        tax
        clc
        rts
bchko2: tay
        pla
        tya
        sec
        rts
bchki1: txa
        pha
        jsr chkin
        jmp bchko3
        .org $E429
words:  .byte " BYTES FREE",13,0
fremes: .byte 147," *** MACVIC BASIC ***",13,0

; A key past 127 in what's typed: pi, which the screen has as $DE, or nothing that prints.
        .org $D37E
ispi:   cmp #$DE
        beq waspi
        cmp #pi
        beq waspi
        inx
        jmp kloop
waspi:  lda #pi
        jmp stuffh
