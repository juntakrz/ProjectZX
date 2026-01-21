; LEGEND:
; OUT: ... , IN: ...  - What subroutine outputs and what it expects to receive in registers or a stack
; R: ... - this registers will be changed by this function, register A is always expected to be changed

	device ZXSPECTRUM48

; RAM allocations

; Actor draw data
; [0] Sprite size X, Y, [1] Frame change delay, [2] Sprite address LSB,
; [3] Sprite address MSB, [4] Sprite stride, [5] Movement state, [6] Movement state's frame index,
; [7] Column index, [8] Row index, [9] X offset, [10] Y offset,
; [11 ... 15] Reserved
	org 0xF500
addrActorData:
	db 0, 1, 0, 5, 7, 0, 0, 2, 2, LOW addrPCSprites, HIGH addrPCSprites, -1, -1, -1, -1, -1
	ds 0xEF

; Actor draw list array
;
; 	Byte 0: Number of drawn actors (actor may consist of multiple sprites)	(0xF5FF)
; 		Byte 0: Actor data index
;		Byte 1: Sprite size X
;		Byte 2: Sprite size Y
;		Byte 3: Sprite frame address LSB
;		Byte 4: Sprite frame address MSB
;		Byte 5: Column index
;		Byte 6: Row index
;		Byte 7: Sprite offsets (signed 4 bits per X, Y)

	org 0xF5FF
addrActorDrawQueue
	ds 0x101
addrActorDrawQueue_end	; 0xF6FF

	org 0xF800
addrFont
	ds 0x300			; 96 printable characters, at 8 bytes per character, require 768 bytes
addrFont_end			; 0xF800 .. 0xFAFF

	org 0xFDF0
addrStackBottom
	ds 0x200
addrStackTop			; 0xFFF0

; Program
	org 0x8000

main:
	ld sp, addrStackTop		; Set stack pointer to the address of 65520
	call setup
	ei
	call loopMain

;
; BEGIN SETUP SUBROUTINES
;

setup:
	xor a
	out (254), a						; Set border colour

	ld b, GREEN
	ld c, PAPER_BLACK | BIT_BRIGHT
	call setScreenColours

	call createCustomFont
	call spawnPlayerChar

	ret

;
; END SETUP SUBROUTINES
;

;
; BEGIN MAIN LOOP SUBROUTINES
;

loopMain:
	halt
	call drawActors
	jr loopMain

drawActors:
	ld hl, addrActorDrawQueue
	ld d, HIGH addrActorData
	ld a, (hl)					; Draw instance count
	inc hl						; HL now points at 0xF600 and LSB can be used to store up to 32 actors
__drawActors_loop:
	ex af, af'					; Free up A register for the duration of a loop run

	ld a, (hl)					; Get actor data offset
	rla
	rla
	rla
	rla							; Stride is 16 bytes in between actor data records
	ld e, a

	push hl						; store current actor draw queue address on top of the stack and free up HL

	ex de, hl					; HL now contains an address pointing exactly at a required actor data
	ld a, (hl)					; Delay left until the next frame if available
	jr nz, __drawActors_skip	; No need to redraw anything if frame change delay > 0

	inc l
	ld e, (hl)
	inc l
	ld d, (hl)					; DE now contains this actor's sprite data address

	inc l						; HL now points at a sprite stride
	xor b
	ld c, (hl)

	inc l
	ld a, (hl)					; Get movement state

	cp 0						; Idle
	jr nz, __drawActors_isMoving
	; Code for idling
	jr __drawActors_getPos

__drawActors_isMoving:
	cp 1						; Moving
	jr nz, __drawActors_isJumping

	; The actor is moving, so determine the new sprite based on the current frame
	inc l
	ld a, (hl)					; Get frame index, increase it and modulo by the total of 2 frames used for movement
	inc a
	and %00000001
	inc a

	ex de, hl					; Move sprite address into HL for striding
__drawActors_isMovingStride:
	add hl, bc
	dec a
	jr nz, __drawActors_isMovingStride

	jr __drawActors_getPos

__drawActors_isJumping:
	cp 2						; Jumping
	jr nz, __drawActors_skip	; Error, provided number is outside of movement states

__drawActors_getPos:

__drawActors_skip:
	ex af, af'
	dec a
	jr nz, __drawActors_loop

	ret

;
; END MAIN LOOP SUBROUTINES
;

;
; BEGIN CHARACTER SUBROUTINES
;

spawnPlayerChar:
	; Test setup, will be changed later on

	; Draw list setup
	; Sprite instance draw count
	ld hl, addrActorDrawQueue
	ld (hl), 1
	inc hl

	; Address of the first (player character) actor data
	ld (hl), LOW addrActorData
	inc hl
	ld (hl), HIGH addrActorData
	inc hl

	; Frame index
	ld (hl), 1
	inc hl

	; Load actor location and offset from its data
	ex de, hl
	ld hl, addrActorData
	ld bc, 0x04
	ldir

	ret
;
; END CHARACTER SUBROUTINES
;

;
; BEGIN INIT SUBROUTINES
;

; OUT: 0, IN: 0
createCustomFont:
	ld hl, zxAddrFontData		; Address of system font
	ld de, addrFont 			; address of new font
	ld bc, addrFont_end - addrFont
__createCustomFont_loop:
	ld a, (hl)
	rra							; Shift text graphics bits right and OR them to make the font fatter
	or (hl)						; A classic in ZX Spectrum software!
	ld (de), a
	inc hl
	inc de
	dec bc
	ld a, b						; If both B and C reached zero = Z flag will be marked using OR
	or c						; As A will be zero
	jr nz, __createCustomFont_loop

	; Change the system variable to point to the new font
	; Spectrum expects the pointer to the start of the ASCII table, which is just 32 symbols earlier
	; These symbols are "special" and are used in system calls, won't be needed by the custom text graphics drawing
	ld hl, addrFont - 0x100
	ld (zxAddrFontPtr), hl

	ret
;
; END INIT SUBROUTINES
;
	
;
; BEGIN PRINT SUBROUTINES
;

; OUT: 0, IN: char (A), pScreenAddr (HL), R: BC (drawTile), DE, HL
printChar:
	; Store an address in the custom font table into DE
	sub 0x20					; Make the printable chars (start with space at value 32) have a base value of 0
	ex de, hl					; Store screen address in DE
	ld h, 0
	ld l, a
	add hl, hl					; Calculate a 16 bit offset into the custom font table: (char value - 32) * 8
	add hl, hl
	add hl, hl
	ld a, h
	add a, HIGH addrFont		; Add the MSB of the custom font address, as LSB is defined as 0
	ld h, a
	ex de, hl					; Swap the result into DE, while restoring screen address to HL

	; Print character graphics, values in DE and HL are used and modified by this subroutine
	call drawTile

	ret

; OUT: 0, IN: char (A), pScreenAddr (HL), R: BC (drawSprite), DE, HL
printSpriteChar:
	; Store an address in the custom font table into DE
	sub 0x20					; Make the printable chars (start with space at value 32) have a base value of 0
	ex de, hl					; Store screen address in DE
	ld h, 0
	ld l, a
	add hl, hl					; Calculate a 16 bit offset into the custom font table: (char value - 32) * 8
	add hl, hl
	add hl, hl
	ld a, h
	add a, HIGH addrFont		; Add the MSB of the custom font address, as LSB is defined as 0
	ld h, a
	ex de, hl					; Swap the result into DE, while restoring screen address to HL

	; Print character graphics, values in DE and HL are used and modified by this subroutine
	call drawSprite

	ret

; OUT: 0, IN: pScreenAddr (HL), pString (DE), R: BC (drawTile), DE, HL
printStr:
	; Any string provided must end with 0 to exit this function
	ld a, (de)
	cp 0
	jr z, __printStr_return

	; Print character, DE and HL are pushed onto the stack because drawTile will modify them
	push de
	call printChar
	pop de
	inc hl
	inc de
	jr printStr
__printStr_return:
	ret

; OUT: 0, IN: pScreenAddr (HL), pString (DE), R: BC (drawSprite), DE, HL
printSpriteStr:
	; Any string provided must end with 0 to exit this function
	ld a, (de)
	cp 0
	jr z, __printSpriteStr_return

	; Print character, DE and HL are pushed onto the stack because drawTile will modify them
	push de
	call printSpriteChar
	pop de
	inc hl
	inc de
	jr printSpriteStr
__printSpriteStr_return:
	ret

;
; END PRINT SUBROUTINES
;

;
; BEGIN GRAPHICS SUBROUTINES
;

; OUT: 0, IN: pScreenAddress (HL), pTileAddress (DE), R: BC, DE
; This subroutine makes a vertical draw check and should be used only for expected crossblock draws
drawSprite:
	ld b, 8						; Tile is 8 bytes or 8x8 pixels
	or 1						; Z flag is used to track if a screen block crossing happened
	ex af, af'					; Preserve this flag in a shadow register
__drawSprite_loop:
	ld a, (de)					; Get tile value
	ld (hl), a					; Store tile value
	inc de						; Move tile pointer forward by 1 byte

	; Block locality check of the next pixel row
	ld a, h
	and %11111000				; Set MSB as if it's right at the start of the next screen block
	add %00001000				; By clearing lower bits and adding 2048
	inc h						; Move screen pointer to the next bit row (offset 256 bytes, see ZX screen memory structure)
	sub h						; If increasing H made lower bits overflow and add 2048 (1 << 3) bit - it's a new block
	jr nz, __drawSprite_continue	; If not - skip the following instructions
	ld a, l
	xor %11100000				; First 3 bits represent the row index, set it to 0 for the new block
	ld l, a
	ex af, af'
	xor a						; Set A to 0 to tell the code that the block adjustment happened
	ex af, af'

__drawSprite_continue:
	djnz __drawSprite_loop
	ld a, h						; Restore HL to its previous value
	sub 8						; This is faster than preserving HL with PUSH and POP (15 vs 21 cycles)
	ld h, a
	ex af, af'
	ret nz

	ld a, l
	xor %11100000
	ld l, a

	ret

; OUT: 0, IN: pScreenAddress (HL), pTileAddress (DE), R: BC, DE
; This subroutine should only be used with a pointer to column-row based screen tile address
drawTile:
	ld b, 8						; Tile is 8 bytes or 8x8 pixels
__drawTile_loop:
	ld a, (de)					; Get tile value
	ld (hl), a					; Store tile value
	inc de						; Move tile pointer forward by 1 byte
	inc h						; Move screen pointer to the next bit row (offset 256 bytes, see ZX screen memory structure)
	djnz __drawTile_loop
	ld a, h						; Restore HL to its previous value
	sub 8						; This is faster than preserving HL with PUSH and POP (15 vs 21 cycles)
	ld h, a

	ret

;
; END GRAPHICS SUBROUTINES
;

;
; BEGIN COLOUR SUBROUTINES
;

/* inline setCellInkAndPaper, provide paper and ink colours inside a single register:
	ld a, (hl)
	and %11000000
	or r
	ld (hl), a
	
	ret
*/

; OUT: 0, IN: ink (B), paper (C), pAttribAddress (HL)
setCellInkAndPaper:
	ld a, (hl)
	and %11000000
	or b
	or c
	ld (hl), a
	
	ret

; OUT: 0, IN: value (B), pAttribAddress (HL)
setCellInk:
	ld a, (hl)
	and %11111000
	or b
	ld (hl), a
	
	ret

setCellPaper:
	ld a, (hl)
	and %11000111
	or b
	ld (hl), a
	
	ret

setCellBright:
	ld a, (hl)
	and %10111111
	or b
	ld (hl), a
	
	ret

setCellFlash:
	ld a, (hl)
	and %01111111
	or b
	ld (hl), a
	
	ret

; Fill the screen with ink color (B) and paper colour (C)
setScreenColours:
	; Combine ink and colour into the same byte
	ld a, c
	or b
	
	; Change all screen attributes
	ld bc, 0x5800
	ex af, af'
	ld a, 0x5B					; A is used for color storage, A' for exit address comparison
__setScreenColours_loop:
	ex af, af'
	ld (bc), a
	ex af, af'
	inc bc
	cp b
	jr nz, __setScreenColours_loop

	ret

;
; END COLOUR SUBROUTINES
;

;
; BEGIN GRAPHICS MEMORY SUBROUTINES
;

; Linear coordinates to ZX screen space conversion formula
;
; Bits are indexed right to left, from the most to the least significant
; Spectrum's screen space is split into 3 blocks 2048 bytes each (for a total of 256 * 192 pixels), at 32 bytes per row
; Each block effectively has 8 groups of 8 pixel rows where every linear address increase jumps 8 pixel rows until looping back
; E.g. the first row of pixels would be at the offset of 0 * 32, but the second row at the offset of 9 * 32,
; Offset of 8 * 32 thus will access the first row of the 2nd group, 16 * 32 - a 3rd and so on
; In essence the formula for the local block access is: ((Y % 8 * 8) + ((Y % 64) / 8)) * 32 + (Y / 64 * 2048) + X
;
; X (horizontal)
; Bits 4..0: Linear horizontal byte offset, can ever be 0..31 -> L, bits 4..0			
;			
; Y (vertical)
; Bits 7, 6: Block index -> H, bits 5, 4			
; Bits 5, 4, 3: Vertical "tile" index (group of 8 pixel rows) -> L, bits 7, 6, 5	
; Bits 2, 1, 0: Vertical pixel row index inside the "tile" -> H,  bits 2, 1, 0			

; OUT: screenAddress (HL), IN: pixelX (B), pixelY (C), R: HL
getScreenPtr:
	; Calculate address LSB
	ld a, c
	and %00111000
	rla
	rla
	or b
	ld l, a
	
	; Calculate address MSB
	ld a, c
	and %00000111
	ld h, a
	ld a, c
	and %11000000
	rra
	rra
	rra
	or h
	or 0x40
	ld h, a

	ret

; OUT: screenAddress (HL), IN: currentAddess (HL)
getScreenNextLinePtr:
	ld a, h						; Make a copy of H, remove local block bits and add 2048 byte offset to it
	and %11111000				; Increase a value of H by 1 (add 256 bytes, which is a row below on the screen)
	add %00001000				; If the next row is in the next block - block's local address bits should overflow
	inc h						; Resulting in an equal comparison and requiring some extra math to return a proper
	cp h
	ret nz

; OUT: pScreenAddress (HL), IN: column (B), row (C), R: HL
getScreenCellPtr:
	; Get block row offset, (row % 8) * 32 + column
	ld a, c						; Get the original row index
	and %00000111
	rrca						; Bit shift of (a << n) is equal to a * (2^n)
	rrca						; Or bit rotation (a >> 8 - n) if n > 4 to save cycles
	rrca						; a * 32 (0 .. 224)
	or b						; Add column index (0 .. 31) which OR nicely into empty bits
	ld l, a

	; Get block offset and store it in an MSB, each screen block is 2048 bytes or (a * 256) << 3
	ld a, c
	and %00011000				; Each screen block is 2048 bytes, using this mask is effectively row / 8 * 2048
	or 0x40						; Because this byte is treated as MSB of address, adding 0x40 for the final address
	ld h, a						; Combine MSB and LSB for the final address

	ret

; OUT: pAttributeAddress (HL), IN: column (B), row (C), R: HL
getAttribCellPtr:
	ld a, c						; Calculate address MSB
	and %00011000
	rra
	rra
	rra
	add a, 0x58
	ld h, a
	
	ld a, c						; Calculate address LSB
	and %00000111
	rrca
	rrca
	rrca
	or b
	ld l, a

	ret
;
; END GRAPHICS MEMORY SUBROUTINES
;

strHello:
	db "Project ZX", 0

; Predefined animation sprite pointer change delays and how much of a delay is left
; [0] = Character idle, [1] = Character walking
addrAnimDelays:
	db -1, 7, 0, 0, 0, 0, 0, 0

artDiamond:
	db 0x18, 0x3C, 0x7E, 0xFF, 0xFF, 0x7E, 0x3C, 0x18	; 8x8 diamond

; 2 bytes for sprite instance size determine stride, size times: 1 idle frame, 2 walking frames
addrPCSprites:
	db 0x02, 0x02				; Sprite instance consists of 2x2 sprites (4 x 8 bytes per sprite frame)
	incbin "../data/playerChar.bin"

; ZX Spectrum ROM routines and data
zxChOutput: 		equ 0x1601

zxPrint:			equ 0x230C

zxAddrFontData:		equ 0x3D00

zxAddrFontPtr:		equ 0x5C36

colors:
BLACK				equ 0
BLUE				equ 1
RED					equ 2
MAGENTA				equ 3
GREEN				equ 4
CYAN				equ 5
YELLOW				equ 6
WHITE				equ 7
PAPER_BLACK			equ 0
PAPER_BLUE			equ BLUE << 3
PAPER_RED			equ RED << 3
PAPER_MAGENTA		equ MAGENTA << 3
PAPER_GREEN			equ GREEN << 3
PAPER_CYAN			equ CYAN << 3
PAPER_YELLOW		equ YELLOW << 3
PAPER_WHITE			equ WHITE << 3
BIT_BRIGHT			equ 1 << 6
BIT_FLASH			equ 1 << 7

	savetap "build/ProjectZX.tap", main
	savesna "build/ProjectZX.sna", main