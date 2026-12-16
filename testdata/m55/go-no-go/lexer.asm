; M55 go/no-go: the integer lexer core (same steps as frontend lex) in
; register bytecode. In: r1 = source length. Out: r2 = token count,
; r31 = 0 on success, 1 on lexical error, 2 on interpolation (unsupported).
; r0 pos, r3 current, r4 class, r7 start, r8 depth, r9 opened,
; r10 next limit probe, r11 second byte, r13 kind, r14 opening, r15 outer,
; r16-r17 scratch, r20 = 262144, r21 = 0.
        LI   r20, 262144
loop:   BGE  r0, r1, done
        LDS  r3, r0
        LDC  r4, r3
        BEQI r4, 1, ws
        BEQI r3, '/', slash
classes:
        BEQI r4, 2, ident
        BEQI r4, 3, number
        BEQI r3, '$', dollar
        BEQI r3, '"', quote
        BEQI r3, 39, quote
        BEQI r3, 96, quote
        JMP  symbol
ws:     ADDI r0, r0, 1
tail:   BLT  r20, r2, fail
        JMP  loop

slash:  ADDI r5, r0, 1
        BGE  r5, r1, classes
        LDS  r6, r5
        BEQI r6, '/', line
        BEQI r6, '*', block
        JMP  classes
line:   ADDI r0, r0, 2
lineL:  BGE  r0, r1, tail
        LDS  r6, r0
        BEQI r6, 10, tail
        ADDI r0, r0, 1
        JMP  lineL
block:  ADDI r0, r0, 2
blockL: ADDI r5, r0, 1
        BGE  r5, r1, fail
        LDS  r6, r0
        BNEI r6, '*', blockN
        LDS  r6, r5
        BEQI r6, '/', blockE
blockN: ADDI r0, r0, 1
        JMP  blockL
blockE: ADDI r0, r0, 2
        JMP  tail

ident:  MOV  r7, r0
        ADDI r0, r0, 1
identL: BGE  r0, r1, identD
        LDS  r6, r0
        LDC  r6, r6
        BLTI r6, 2, identD
        ADDI r0, r0, 1
        JMP  identL
identD: SUB  r5, r0, r7
        BNEI r5, 3, identE
        LDS  r6, r7
        BNEI r6, 'e', identE
        ADDI r5, r7, 1
        LDS  r6, r5
        BNEI r6, 'o', identE
        ADDI r5, r7, 2
        LDS  r6, r5
        BNEI r6, 'f', identE
        BLEI r8, 0, identE
        SUBI r5, r8, 1
        BLEI r5, 255, eofOK
        LI   r5, 255
eofOK:  STKR r14, r5
        LI   r16, 257
        TOKW r14, 4, r16
identE: LI   r13, 1
        CALL plain
        JMP  tail

number: MOV  r7, r0
        ADDI r0, r0, 1
numL:   BGE  r0, r1, numD
        LDS  r6, r0
        LDC  r6, r6
        BLTI r6, 2, numD
        ADDI r0, r0, 1
        JMP  numL
numD:   LI   r13, 2
        CALL plain
        JMP  tail

dollar: ADDI r5, r0, 1
        BGE  r5, r1, symbol
        LDS  r6, r5
        BNEI r6, '"', symbol
        LI   r31, 2
        HALT

quote:  MOV  r7, r0
        ADDI r0, r0, 1
        LI   r17, 0
quoteL: BGE  r0, r1, quoteE
        BNEI r17, 0, quoteE
        LDS  r6, r0
        ADDI r0, r0, 1
        BNE  r6, r3, quoteN
        LI   r17, 1
        JMP  quoteL
quoteN: BEQI r3, 96, quoteL
        BNEI r6, 92, quoteL
        BGE  r0, r1, quoteL
        ADDI r0, r0, 1
        JMP  quoteL
quoteE: BEQI r17, 0, fail
        LI   r13, 4
        BNEI r3, 39, quoteW
        LI   r13, 5
quoteW: CALL plain
        JMP  tail

symbol: BLT  r0, r10, symGo
        BGE  r20, r1, symGo
        ADDI r10, r0, 4096
symGo:  MOV  r7, r0
        ADDI r0, r0, 1
        LI   r11, 0
        BGE  r0, r1, symP
        LDS  r6, r0
        CALL joins
        BEQI r16, 0, symP
        MOV  r11, r6
        ADDI r0, r0, 1
symP:   CALL prec
        LI   r13, 6
        TOKW r2, 0, r13
        TOKW r2, 1, r7
        TOKW r2, 2, r0
        TOKW r2, 3, r16
        TOKW r2, 4, r21
        TOKW r2, 5, r21
        BEQI r3, '{', open
        BEQI r3, '}', close
        JMP  symD
open:   BGEI r8, 256, openDp
        BNE  r8, r9, openS
        ADDI r9, r9, 1
openS:  STKW r8, r2
        LI   r16, 1
        TOKW r2, 4, r16
        JMP  openI
openDp: BNEI r8, 256, openI
        LI   r5, 255
        STKR r14, r5
        LI   r16, 257
        TOKW r14, 4, r16
openI:  ADDI r8, r8, 1
        JMP  symD
close:  BLEI r8, 0, symD
        SUBI r8, r8, 1
        BGEI r8, 256, symD
        STKR r14, r8
        TOKW r14, 5, r2
        BLEI r8, 0, symD
        SUBI r5, r8, 1
        STKR r15, r5
        TOKR r16, r14, 4
        ADDI r16, r16, 1
        TOKR r17, r15, 4
        BGE  r17, r16, symD
        TOKW r15, 4, r16
symD:   ADDI r2, r2, 1
        JMP  tail

done:   LI   r13, 7
        MOV  r7, r1
        MOV  r0, r1
        CALL plain
        HALT
fail:   LI   r31, 1
        HALT

; plain token: class r13, start r7, end r0, zero precedence and body fields.
plain:  TOKW r2, 0, r13
        TOKW r2, 1, r7
        TOKW r2, 2, r0
        TOKW r2, 3, r21
        TOKW r2, 4, r21
        TOKW r2, 5, r21
        ADDI r2, r2, 1
        RET

; joins(first r3, next r6) -> r16
joins:  LI   r16, 0
        BNEI r6, '=', jSame
        BEQI r3, ':', jYes
        BEQI r3, '=', jYes
        BEQI r3, '!', jYes
        BEQI r3, '<', jYes
        BEQI r3, '>', jYes
        BEQI r3, '+', jYes
        BEQI r3, '-', jYes
        BEQI r3, '*', jYes
        BEQI r3, '/', jYes
        BEQI r3, '%', jYes
        RET
jSame:  BNE  r6, r3, jGt
        BEQI r3, '&', jYes
        BEQI r3, '|', jYes
        BEQI r3, '+', jYes
        BEQI r3, '-', jYes
        BEQI r3, '<', jYes
        BEQI r3, '>', jYes
        RET
jGt:    BNEI r6, '>', jCaret
        BEQI r3, '-', jYes
        BEQI r3, '|', jYes
        RET
jCaret: BNEI r3, '&', jRet
        BEQI r6, '^', jYes
jRet:   RET
jYes:   LI   r16, 1
        RET

; prec(first r3, second r11) -> r16
prec:   LI   r16, 0
        BNEI r11, 0, pTwo
        BEQI r3, '<', p3
        BEQI r3, '>', p3
        BEQI r3, '+', p4
        BEQI r3, '-', p4
        BEQI r3, '|', p4
        BEQI r3, '^', p4
        BEQI r3, '*', p5
        BEQI r3, '/', p5
        BEQI r3, '%', p5
        BEQI r3, '&', p5
        RET
pTwo:   BNEI r3, '|', pAmp
        BEQI r11, '|', p1
        RET
pAmp:   BNEI r3, '&', pEq
        BEQI r11, '&', p2
        BEQI r11, '^', p5
        RET
pEq:    BNEI r11, '=', pShl
        BEQI r3, '=', p3
        BEQI r3, '!', p3
        BEQI r3, '<', p3
        BEQI r3, '>', p3
        RET
pShl:   BNEI r3, '<', pShr
        BEQI r11, '<', p5
        RET
pShr:   BNEI r3, '>', pRet
        BEQI r11, '>', p5
pRet:   RET
p1:     LI   r16, 1
        RET
p2:     LI   r16, 2
        RET
p3:     LI   r16, 3
        RET
p4:     LI   r16, 4
        RET
p5:     LI   r16, 5
        RET
