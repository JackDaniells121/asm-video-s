// =============================================================================
//  A S S E M B L Y   --   a robotics demo, 100% hand-written ARM64 assembly
//
//  No libraries, no GPU, no frameworks. Every pixel of every frame is computed
//  with integer and scalar-FP instructions and streamed straight to a file
//  descriptor as raw RGBA, then piped into ffmpeg.
//
//      ./robotics - 0 360 | ffmpeg -f rawvideo -pix_fmt rgba -s 960x540 ...
//
//  Draw order:
//    sky gradient -> striped sun -> perspective floor grid -> glow stack ->
//    conveyor crates -> 2-link robot arm -> welding sparks -> typography/HUD
//
//  Register conventions
//    x20 = current frame        x25 = horizon
//    x26 = sun x                x27 = sun y
//    helpers only touch x0-x17 unless they save/restore x19-x28.
// =============================================================================

    .equ W,      960
    .equ H,      540
    .equ STRIDE, 3840            // W*4
    .equ HY,     300             // horizon row
    .equ FRAMES, 360             // 12 s @ 30 fps

// -----------------------------------------------------------------------------
    .section __TEXT,__text
    .p2align 2
    .globl _main

// ================================================================ main =======
_main:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]

    cmp w0, #4
    b.lt .Lusage

    mov x21, x1
    ldr x0, [x21, #8]            // output path
    ldrb w9, [x0]
    cmp w9, #'-'
    b.ne .Lopen
    mov w0, #1
    b .Lfd
.Lopen:
    mov w1, #0x601               // O_WRONLY|O_CREAT|O_TRUNC
    mov w2, #420                 // 0644
    mov x16, #5
    svc #0x80
    b.cs .Lfail
.Lfd:
    mov x23, x0

    ldr x0, [x21, #16]
    bl atoi
    mov w20, w0                  // first frame
    ldr x0, [x21, #24]
    bl atoi
    mov w24, w0                  // frame count

    mov w25, #HY
    cmp w24, #0
    b.le .Ldone

.Lframe:
    bl frame_render

    adrp x1, framebuf@PAGE
    add  x1, x1, framebuf@PAGEOFF
    ldr  x2, =2073600
    mov  x0, x23
    bl write_all

    add w20, w20, #1
    subs w24, w24, #1
    b.ne .Lframe

.Ldone:
    mov x0, x23
    mov x16, #6
    svc #0x80
    mov w0, #0
    b .Lret

.Lusage:
    adrp x1, msg_usage@PAGE
    add  x1, x1, msg_usage@PAGEOFF
    mov  x2, #msg_usage_len
    mov  x0, #2
    mov  x16, #4
    svc #0x80
.Lfail:
    mov w0, #1
.Lret:
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// write_all(x0=fd, x1=buf, x2=len)
write_all:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    mov x9, x0
1:  cbz x2, 3f
    mov x0, x9
    mov x16, #4
    svc #0x80
    b.cs 3f
    cbz x0, 3f
    add x1, x1, x0
    sub x2, x2, x0
    b 1b
3:  ldp x29, x30, [sp], #32
    ret

// atoi(x0) -> w0
atoi:
    mov w1, #0
1:  ldrb w2, [x0], #1
    sub w2, w2, #'0'
    cmp w2, #9
    b.hi 2f
    mov w3, #10
    madd w1, w1, w3, w2
    b 1b
2:  mov w0, w1
    ret

// ======================================================== frame render ======
frame_render:
    stp x29, x30, [sp, #-16]!
    mov x29, sp

    mov w0, #23
    mul w0, w20, w0
    bl sin_q
    mov w1, #30
    mul w0, w0, w1
    asr w0, w0, #15
    add w26, w0, #470            // sun x
    mov w27, #248                // sun y

    bl render_bg
    bl render_stars
    bl render_sun
    bl render_skyline
    bl render_glow
    bl render_crates
    bl render_arm
    bl render_sparks
    bl render_hud

    ldp x29, x30, [sp], #16
    ret

// =========================================================== sky / floor ====
render_bg:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    adrp x22, framebuf@PAGE
    add  x22, x22, framebuf@PAGEOFF
    mov w9, #0
    mov x19, #0
// ---- sky ------------------------------------------------------------------
.Lsky:
    mov w11, #46
    mul w11, w9, w11
    mov w12, #HY
    sdiv w11, w11, w12
    add w11, w11, #6             // r
    mov w13, #10
    mul w13, w9, w13
    sdiv w13, w13, w12
    add w13, w13, #6             // g
    mov w14, #42
    mul w14, w9, w14
    sdiv w14, w14, w12
    add w14, w14, #22            // b
    orr w1, w11, w13, lsl #8
    orr w1, w1, w14, lsl #16
    orr w1, w1, #0xFF000000
    add x0, x22, x19
    bl fill_row
    add x19, x19, #STRIDE
    add w9, w9, #1
    cmp w9, #HY
    b.ne .Lsky

// ---- floor ----------------------------------------------------------------
    add w9, w25, #1
.Lfloor_row:
    sub w10, w9, #HY             // dy >= 1
    ldr w14, =34078720
    sdiv w14, w14, w10           // Zq
    lsr w15, w14, #16
    add w15, w15, #25
    mov w17, #6375
    sdiv w17, w17, w15           // fog = 255*25/(25+Z)

    mov w11, #52429
    sdiv w11, w11, w10           // kg : Q16 cells per pixel
    mov w12, w11
    add w12, w12, w12, lsr #1    // thr = 1.5 kg
    mov w13, #255
    mov w0, #2500
    cmp w11, w0
    b.le .Lkg_ok
    mov w0, #6000
    sub w0, w0, w11
    cmp w0, #0
    csel w0, w0, wzr, gt
    mov w13, #255
    mul w0, w0, w13
    mov w13, #3500
    sdiv w0, w0, w13
    mov w13, w0
.Lkg_ok:
    lsl w13, w13, #16
    sdiv w13, w13, w12           // invthr

    mov w6, #48
    mul w6, w17, w6
    lsr w6, w6, #8
    add w6, w6, #6               // base r
    mov w7, #58
    mul w7, w17, w7
    lsr w7, w7, #8
    add w7, w7, #8               // base g
    mov w5, #76
    mul w5, w17, w5
    lsr w5, w5, #8
    add w5, w5, #12              // base b

    // ---- horizontal grid lines -------------------------------------------
    ldr w0, =52429
    mul x0, x14, x0
    lsr x0, x0, #16
    ldr w1, =16384
    mul w1, w20, w1
    sub x0, x0, x1
    and w0, w0, #0xFFFF
    sub w1, w0, #0x10000
    neg w1, w1
    cmp w0, #0x8000
    csel w0, w0, w1, ls           // distance to cell edge
    mov w1, w10
    mul w1, w1, w1
    ldr w2, =27300000
    sdiv w2, w2, w1              // Q16 cells per pixel (vertical)
    mov w3, w2
    add w3, w3, w3, lsr #1       // thr
    sub w4, w3, w0
    cmp w4, #0
    csel w4, w4, wzr, gt
    mov w15, #255
    lsl w15, w15, #16
    sdiv w15, w15, w3
    mul w4, w4, w15
    lsr w4, w4, #16              // alpha
    mov w15, #255
    mov w0, #2000
    cmp w2, w0
    b.le .Lhz_ok
    mov w0, #6000
    sub w0, w0, w2
    cmp w0, #0
    csel w0, w0, wzr, gt
    mov w15, #255
    mul w0, w0, w15
    mov w15, #4000
    sdiv w0, w0, w15
    mov w15, w0
.Lhz_ok:
    mul w4, w4, w15
    lsr w4, w4, #8
    mov w0, #36
    mul w0, w4, w0
    lsr w0, w0, #8
    add w6, w6, w0
    mov w0, #100
    mul w0, w4, w0
    lsr w0, w0, #8
    add w7, w7, w0
    mov w0, #130
    mul w0, w4, w0
    lsr w0, w0, #8
    add w5, w5, w0

    mov w16, #255
    cmp w6, w16
    csel w6, w6, w16, ls
    cmp w7, w16
    csel w7, w7, w16, ls
    cmp w5, w16
    csel w5, w5, w16, ls
    orr w10, w6, w7, lsl #8
    orr w10, w10, w5, lsl #16
    orr w10, w10, #0xFF000000    // base packed

    add x0, x22, x19
    add x8, x0, #STRIDE
    mov w2, #480
    mul w2, w2, w11
    neg w2, w2                   // gx at pixel 0
.Lpx:
    and w17, w2, #0xFFFF
    sub w15, w17, #0x10000
    neg w15, w15
    cmp w17, #0x8000
    csel w15, w17, w15, ls
    sub w15, w12, w15
    cmp w15, #0
    b.le .Lpx_plain
    mul w15, w15, w13
    lsr w15, w15, #16            // alpha
    mov w1, #70
    mul w1, w15, w1
    lsr w1, w1, #8
    add w1, w1, w6
    cmp w1, w16
    csel w1, w1, w16, ls
    mov w17, #200
    mul w17, w15, w17
    lsr w17, w17, #8
    add w17, w17, w7
    cmp w17, w16
    csel w17, w17, w16, ls
    mov w3, #225
    mul w3, w15, w3
    lsr w3, w3, #8
    add w3, w3, w5
    cmp w3, w16
    csel w3, w3, w16, ls
    orr w4, w1, w17, lsl #8
    orr w4, w4, w3, lsl #16
    orr w4, w4, #0xFF000000
    str w4, [x0], #4
    add w2, w2, w11
    cmp x0, x8
    b.ne .Lpx
    b .Lfloor_next
.Lpx_plain:
    str w10, [x0], #4
    add w2, w2, w11
    cmp x0, x8
    b.ne .Lpx
.Lfloor_next:
    add x19, x19, #STRIDE
    add w9, w9, #1
    cmp w9, #H
    b.ne .Lfloor_row

    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
fill_row:
    orr x2, x1, x1, lsl #32
    mov w3, #(W/2)
1:  str x2, [x0], #8
    subs w3, w3, #1
    b.ne 1b
    ret


// ================================================================ stars =====
render_stars:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov w19, #0
.Lst_loop:
    cmp w19, #150
    b.ge .Lst_done
    mov w0, #7919
    mul w0, w19, w0
    ldr w1, =12345
    add w0, w0, w1
    mov w1, #13
    mul w1, w0, w1
    lsr w1, w1, #5
    and w1, w1, #1023
    cmp w1, #W
    b.ge .Lst_next
    str w1, [sp, #48]
    mov w2, #29
    mul w2, w0, w2
    lsr w2, w2, #8
    and w2, w2, #255
    cmp w2, #HY
    b.ge .Lst_next
    str w2, [sp, #52]
    lsr w3, w0, #9
    and w3, w3, #63
    add w3, w3, #55
    mov w4, #97
    mul w4, w19, w4
    mov w5, #9
    mul w5, w20, w5
    add w4, w4, w5
    mov w0, w4
    bl sin_q
    lsr w0, w0, #9
    add w3, w3, w0
    mov w4, #25
    cmp w3, w4
    csel w3, w3, w4, gt
    mov w4, #255
    cmp w3, w4
    csel w3, w3, w4, ls
    mov w4, #175
    mul w4, w3, w4
    lsr w4, w4, #8
    mov w5, #215
    mul w5, w3, w5
    lsr w5, w5, #8
    orr w4, w4, w5, lsl #8
    orr w4, w4, w3, lsl #16
    mov w3, w4
    ldr w0, [sp, #48]
    ldr w1, [sp, #52]
    mov w2, #1
    mov w4, #150
    bl disc_add
.Lst_next:
    add w19, w19, #1
    b .Lst_loop
.Lst_done:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// ================================================================== sun =====
render_sun:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w8, #172
    mul w8, w8, w8               // r2
    sub w9, w27, #172
    cmp w9, #0
    csel w9, w9, wzr, gt
    mov w19, w9
    add w10, w27, #172
    cmp w10, #HY
    csel w10, w10, w25, ls       // bottom
.Lsun_row:
    cmp w19, w10
    b.ge .Lsun_done
    sub w11, w19, w27
    mul w11, w11, w11
    sub w11, w8, w11
    cmp w11, #0
    b.le .Lsun_next
    mov w0, w11
    bl isqrt
    mov w12, w0                  // half width

    cmp w19, w27
    b.lt .Lsun_solid
    and w0, w19, #7
    cmp w0, #2
    b.lo .Lsun_next              // synthwave gaps
.Lsun_solid:
    mov w13, w19
    sub w13, w13, #76
    cmp w13, #0
    csel w13, w13, wzr, gt
    mov w0, #230
    cmp w13, w0
    csel w13, w13, w0, ls
    mov w15, #210
    mul w15, w13, w15
    sdiv w15, w15, w0
    mov w14, #255                // r
    mov w16, #238
    sub w16, w16, w15            // g 238..28
    cmp w16, #0
    csel w16, w16, wzr, gt
    mov w17, #120
    mul w17, w13, w17
    sdiv w17, w17, w0
    add w17, w17, #90            // b 90..210

    sub w0, w26, w12
    add w1, w26, w12
    cmp w0, #0
    csel w0, w0, wzr, gt
    mov w2, #W
    cmp w1, w2
    csel w1, w1, w2, lt
    cmp w1, w0
    b.le .Lsun_next

    orr w2, w14, w16, lsl #8
    orr w2, w2, w17, lsl #16
    orr w2, w2, #0xFF000000
    adrp x9, framebuf@PAGE
    add  x9, x9, framebuf@PAGEOFF
    mov w3, #W
    mul w3, w19, w3
    add w3, w3, w0
    lsl w3, w3, #2
    add x9, x9, x3
    sub w3, w1, w0
1:  str w2, [x9], #4
    subs w3, w3, #1
    b.ne 1b
.Lsun_next:
    add w19, w19, #1
    b .Lsun_row
.Lsun_done:
    ldp x29, x30, [sp], #16
    ret


// ============================================================== skyline =====
render_skyline:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov w19, #0
.Lsk_loop:
    cmp w19, #24
    b.ge .Lsk_done
    mov w0, #7919
    mul w0, w19, w0
    lsr w0, w0, #4
    and w0, w0, #63
    add w21, w0, #16             // height
    mov w0, #42
    mul w20, w19, w0
    sub w20, w20, #12            // x
    // body
    mov w0, w20
    mov w1, #HY
    sub w1, w1, w21
    mov w2, #34
    mov w3, w21
    ldr w4, =0x1C120A            // (10,18,28)
    bl rect_fill
    // top edge
    mov w0, w20
    mov w1, #HY
    sub w1, w1, w21
    mov w2, #34
    mov w3, #1
    ldr w4, =0x5A3218            // (24,50,90)
    bl rect_fill
    // windows (2 columns, up to 4 rows)
    mov w22, #0
.Lsk_win:
    cmp w22, #4
    b.ge .Lsk_ant
    mov w0, #10
    mul w0, w22, w0
    add w0, w0, #8
    cmp w0, w21
    b.ge .Lsk_ant
    mov w1, #HY
    sub w1, w1, w21
    add w1, w1, w0
    mov w0, w20
    add w0, w0, #7
    mov w2, #3
    mov w3, #2
    ldr w4, =0x4A6450            // (80,100,74) warm grey
    and w9, w19, #1
    cbnz w9, 1f
    ldr w4, =0x3C5A78            // (120,90,60)
1:  bl rect_fill
    mov w0, w20
    add w0, w0, #22
    mov w1, #HY
    sub w1, w1, w21
    mov w2, #10
    mul w2, w22, w2
    add w1, w1, w2
    add w1, w1, #8
    mov w2, #3
    mov w3, #2
    ldr w4, =0x3C5A78
    bl rect_fill
    add w22, w22, #1
    b .Lsk_win
.Lsk_ant:
    and w9, w19, #3
    cbnz w9, .Lsk_next
    mov w0, w20
    add w0, w0, #16
    mov w1, #HY
    sub w1, w1, w21
    sub w1, w1, #12
    mov w2, #1
    mov w3, #12
    ldr w4, =0x6E3C1E
    bl rect_fill
    ldr w4, =0x9A6E28
    mov w0, w20
    add w0, w0, #16
    mov w1, #HY
    sub w1, w1, w21
    sub w1, w1, #13
    mov w2, #1
    mov w3, #1
    bl rect_fill
.Lsk_next:
    add w19, w19, #1
    b .Lsk_loop
.Lsk_done:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// ================================================================= glow =====
render_glow:
    stp x29, x30, [sp, #-16]!
    mov x29, sp

    mov w0, #0
    mov w1, #292
    mov w2, #W
    mov w3, #12
    ldr w4, =0x3C123C
    bl rect_add

    mov w0, w26
    mov w1, w27
    mov w2, #330
    ldr w3, =0x3A0E2C
    mov w4, #70
    bl disc_add
    mov w0, w26
    mov w1, w27
    mov w2, #215
    ldr w3, =0x561648
    mov w4, #60
    bl disc_add

    ldp x29, x30, [sp], #16
    ret

// =============================================================== crates =====
render_crates:
    stp x29, x30, [sp, #-160]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov w19, #0
.Lcr_loop:
    cmp w19, #6
    b.ge .Lcr_done

    // Zq = 2.5 + ((i*7 - frame*0.25) mod 16)     (Q16 world units)
    mov w0, #458752
    mul w0, w19, w0
    mov w1, #16384
    mul w1, w20, w1
    sub w0, w0, w1
    mov w1, #0xFFFFF
    and w0, w0, w1
    ldr w1, =163840
    add w0, w0, w1
    str w0, [sp, #64]
    ldr w2, =42598
    sub w1, w0, w2               // near face = Z - 0.65
    str w1, [sp, #68]
    ldr w2, =78643               // 1.2 world
    cmp w1, w2
    b.lt .Lcr_next

    // --- projection (double) ---
    scvtf d0, w1
    mov w2, #65536
    scvtf d1, w2
    fdiv d0, d0, d1              // Zd
    mov w2, #480
    scvtf d8, w2
    mov w2, #520
    scvtf d9, w2
    mov w2, #300
    scvtf d10, w2
    mov w2, #65
    scvtf d11, w2
    mov w2, #100
    scvtf d12, w2
    fdiv d11, d11, d12           // 0.65

    adrp x9, crate_x@PAGE
    add  x9, x9, crate_x@PAGEOFF
    ldr  d1, [x9, w19, sxtw #3]
    fsub d2, d1, d11
    fmul d2, d2, d9
    fdiv d2, d2, d0
    fadd d2, d2, d8
    fcvtzs w21, d2               // u0
    fadd d2, d1, d11
    fmul d2, d2, d9
    fdiv d2, d2, d0
    fadd d2, d2, d8
    fcvtzs w22, d2               // u1

    fdiv d5, d9, d0              // 520/Zd
    fadd d6, d5, d10
    fcvtzs w23, d6               // v bottom
    mov w2, #13
    scvtf d6, w2
    mov w2, #10
    scvtf d7, w2
    fdiv d6, d6, d7              // 1.3
    fmul d6, d6, d9
    fdiv d6, d6, d0
    fsub d6, d5, d6
    fadd d6, d6, d10
    fcvtzs w24, d6               // v top

    mov w9, #0
    cmp w21, #0
    csel w21, w21, w9, gt
    mov w9, #W
    cmp w22, w9
    csel w22, w22, w9, lt
    mov w9, #0
    cmp w24, #0
    csel w24, w24, w9, gt
    mov w9, #H
    cmp w23, w9
    csel w23, w23, w9, lt
    cmp w22, w21
    b.le .Lcr_next
    cmp w23, w24
    b.le .Lcr_next

    // fog from depth
    ldr w0, [sp, #64]
    lsr w0, w0, #16
    mov w1, #13
    mul w0, w0, w1
    mov w1, #255
    sub w1, w1, w0
    cmp w1, #0
    csel w1, w1, wzr, gt
    str w1, [sp, #76]

    // --- body ---
    mov w10, w24                 // y
    adrp x9, framebuf@PAGE
    add  x9, x9, framebuf@PAGEOFF
.Lcr_rows:
    cmp w10, w23
    b.ge .Lcr_edges
    mov w15, #20
    mul w15, w1, w15
    lsr w15, w15, #8
    add w15, w15, #20            // r
    mov w16, #26
    mul w16, w1, w16
    lsr w16, w16, #8
    add w16, w16, #26            // g
    mov w17, #38
    mul w17, w1, w17
    lsr w17, w17, #8
    add w17, w17, #36            // b
    and w0, w10, #7
    cbnz w0, 1f
    add w15, w15, #14
    add w16, w16, #18
    add w17, w17, #22
1:  mov w14, #255
    cmp w15, w14
    csel w15, w15, w14, ls
    cmp w16, w14
    csel w16, w16, w14, ls
    cmp w17, w14
    csel w17, w17, w14, ls
    orr w15, w15, w16, lsl #8
    orr w15, w15, w17, lsl #16
    orr w15, w15, #0xFF000000
    mov w16, #W
    mul w16, w10, w16
    add w16, w16, w21
    lsl w16, w16, #2
    add x0, x9, x16
    sub w16, w22, w21
    lsl w16, w16, #2
    add x3, x0, x16
2:  str w15, [x0], #4
    cmp x0, x3
    b.ne 2b
    add w10, w10, #1
    b .Lcr_rows

.Lcr_edges:
    mov w0, w21
    mov w1, w24
    sub w2, w22, w21
    mov w3, #2
    ldr w4, =0xEBFA82          // cyan-ish lid
    bl rect_add
    mov w0, w21
    add w1, w24, #4
    sub w2, w22, w21
    mov w3, #2
    ldr w4, =0x2E2016
    bl rect_add
    mov w0, w21
    mov w1, w24
    sub w3, w23, w24
    mov w2, #1
    ldr w4, =0xEBC832
    bl rect_add
    sub w0, w22, #1
    mov w1, w24
    sub w3, w23, w24
    mov w2, #1
    ldr w4, =0xEBC832
    bl rect_add
    // bottom rail
    mov w0, w21
    sub w1, w23, #2
    sub w2, w22, w21
    mov w3, #2
    ldr w4, =0x3E8C2E
    bl rect_add
    // glowing panel slit
    mov w0, w21
    add w1, w24, #10
    sub w2, w22, w21
    mov w3, #2
    ldr w4, =0x8C3A14
    bl rect_add
    mov w0, w21
    sub w1, w23, #18
    sub w2, w22, w21
    mov w3, #1
    ldr w4, =0x502810
    bl rect_add
.Lcr_next:
    add w19, w19, #1
    b .Lcr_loop
.Lcr_done:
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #160
    ret

// ================================================================== arm =====
render_arm:
    stp x29, x30, [sp, #-112]!
    mov x29, sp

    mov w0, #31
    mul w0, w20, w0
    bl sin_q
    mov w1, #26
    mul w0, w0, w1
    asr w0, w0, #15
    add w0, w0, #800
    str w0, [sp, #16]            // base x
    mov w0, #560
    str w0, [sp, #20]            // base y

    // shoulder angle
    mov w0, #430
    mul w0, w20, w0
    ldr w1, =38000
    add w0, w0, w1
    bl sin_q
    mov w1, #3100
    mul w0, w0, w1
    asr w0, w0, #15
    ldr w1, =27800
    sub w0, w0, w1
    str w0, [sp, #24]            // a1

    // elbow angle
    mov w0, #560
    mul w0, w20, w0
    ldr w1, =18000
    add w0, w0, w1
    bl sin_q
    mov w1, #2200
    mul w0, w0, w1
    asr w0, w0, #15
    ldr w1, [sp, #24]
    add w0, w0, w1
    ldr w1, =20000
    add w0, w0, w1
    str w0, [sp, #28]            // a2

    // elbow position
    ldr w0, [sp, #24]
    ldr w1, =16384
    add w0, w0, w1
    bl sin_q
    mov w1, #240
    mul w0, w0, w1
    asr w0, w0, #15
    ldr w1, [sp, #16]
    add w0, w0, w1
    str w0, [sp, #32]
    ldr w0, [sp, #24]
    bl sin_q
    mov w1, #240
    mul w0, w0, w1
    asr w0, w0, #15
    ldr w1, [sp, #20]
    add w0, w0, w1
    str w0, [sp, #36]

    // hand position
    ldr w0, [sp, #28]
    ldr w1, =16384
    add w0, w0, w1
    bl sin_q
    mov w1, #190
    mul w0, w0, w1
    asr w0, w0, #15
    ldr w1, [sp, #32]
    add w0, w0, w1
    str w0, [sp, #40]
    ldr w0, [sp, #28]
    bl sin_q
    mov w1, #190
    mul w0, w0, w1
    asr w0, w0, #15
    ldr w1, [sp, #36]
    add w0, w0, w1
    str w0, [sp, #44]

    adrp x9, hand_pos@PAGE
    add  x9, x9, hand_pos@PAGEOFF
    ldr  w0, [sp, #40]
    str  w0, [x9]
    ldr  w0, [sp, #44]
    str  w0, [x9, #4]

    // pedestal
    ldr w0, [sp, #16]
    ldr w1, [sp, #20]
    add w1, w1, #8
    mov w2, #88
    ldr w3, =0x1A120E
    ldr w4, =0xAA8C6E
    bl shade_disc
    ldr w0, [sp, #16]
    ldr w1, [sp, #20]
    add w1, w1, #8
    mov w2, #52
    ldr w3, =0x16100C
    ldr w4, =0x564638
    bl shade_disc

    // glow pass
    ldr w0, [sp, #16]
    ldr w1, [sp, #20]
    ldr w2, [sp, #32]
    ldr w3, [sp, #36]
    mov w4, #30
    mov w5, #1
    bl draw_limb
    ldr w0, [sp, #32]
    ldr w1, [sp, #36]
    ldr w2, [sp, #40]
    ldr w3, [sp, #44]
    mov w4, #26
    mov w5, #1
    bl draw_limb

    // steel pass
    ldr w0, [sp, #16]
    ldr w1, [sp, #20]
    ldr w2, [sp, #32]
    ldr w3, [sp, #36]
    mov w4, #23
    mov w5, #0
    bl draw_limb
    ldr w0, [sp, #32]
    ldr w1, [sp, #36]
    ldr w2, [sp, #40]
    ldr w3, [sp, #44]
    mov w4, #19
    mov w5, #0
    bl draw_limb

    // shoulder joint
    ldr w0, [sp, #16]
    ldr w1, [sp, #20]
    mov w2, #36
    ldr w3, =0x18120E
    ldr w4, =0xCDB496
    bl shade_disc
    ldr w0, [sp, #16]
    ldr w1, [sp, #20]
    mov w2, #24
    ldr w3, =0x0E0A08
    ldr w4, =0x56483C
    bl shade_disc

    // elbow joint
    ldr w0, [sp, #32]
    ldr w1, [sp, #36]
    mov w2, #30
    ldr w3, =0x18120E
    ldr w4, =0xE1C8AA
    bl shade_disc
    ldr w0, [sp, #32]
    ldr w1, [sp, #36]
    mov w2, #17
    ldr w3, =0x0E0A08
    ldr w4, =0x605246
    bl shade_disc

    // hand + tool
    ldr w0, [sp, #40]
    ldr w1, [sp, #44]
    mov w2, #21
    ldr w3, =0x201814
    ldr w4, =0xFAE6D2
    bl shade_disc

    ldr w0, [sp, #40]
    ldr w1, [sp, #44]
    mov w2, #48
    ldr w3, =0xAA6E46
    mov w4, #100
    bl disc_add
    ldr w0, [sp, #40]
    ldr w1, [sp, #44]
    mov w2, #9
    ldr w3, =0x005AB4FF
    mov w4, #190
    bl disc_add

    ldp x29, x30, [sp], #112
    ret

// draw_limb(w0=ax,w1=ay,w2=bx,w3=by,w4=r,w5=mode)   0 steel / 1 glow
// draw_limb(w0=ax,w1=ay,w2=bx,w3=by,w4=r,w5=mode)   0 steel / 1 halo
// Signed-distance capsule: smooth cylinder shading, no stamping seams.
draw_limb:
    stp x29, x30, [sp, #-192]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]
    mov w19, w0                  // ax
    mov w20, w1                  // ay
    sub w21, w2, w0              // dx
    sub w22, w3, w1              // dy
    mul w23, w21, w21
    madd w23, w22, w22, w23      // len2
    mov w24, w4
    cbz w23, .Llimb_degenerate
    mov w25, w5
    cbnz w25, .Llimb_halo
    add w24, w24, #0             // steel radius
    ldr w27, =0x16100E           // dark (14,16,22)
    ldr w28, =0xAA8C6E           // lit (110,140,170)
    b .Llimb_cols
.Llimb_halo:
    add w24, w24, #5
    ldr w27, =0x6E4614           // (20,70,110)
    mov w28, w27
.Llimb_cols:
    // colour ramp tables
    and w0, w27, #0xFF
    str w0, [sp, #96]
    and w1, w28, #0xFF
    sub w1, w1, w0
    str w1, [sp, #100]
    ubfx w0, w27, #8, #8
    str w0, [sp, #104]
    ubfx w1, w28, #8, #8
    sub w1, w1, w0
    str w1, [sp, #108]
    ubfx w0, w27, #16, #8
    str w0, [sp, #112]
    ubfx w1, w28, #16, #8
    sub w1, w1, w0
    str w1, [sp, #116]

    mul w5, w24, w24             // r2
    smull x26, w5, w23           // r2*len2
    mul x26, x26, x23            // T = r2*len2*len2

    add w10, w19, w21            // bx
    add w11, w20, w22            // by
    mov w7, w19
    cmp w7, w10
    csel w7, w7, w10, lt
    sub w7, w7, w24              // x0
    mov w8, w19
    cmp w8, w10
    csel w8, w8, w10, gt
    add w8, w8, w24              // x1
    mov w9, w20
    cmp w9, w11
    csel w9, w9, w11, lt
    sub w9, w9, w24              // y0
    mov w12, w20
    cmp w12, w11
    csel w12, w12, w11, gt
    add w12, w12, w24            // y1
    cmp w7, #0
    csel w7, w7, wzr, gt
    mov w13, #W
    cmp w8, w13
    csel w8, w8, w13, lt
    cmp w9, #0
    csel w9, w9, wzr, gt
    mov w13, #H
    cmp w12, w13
    csel w12, w12, w13, lt
    str w7, [sp, #120]
    str w8, [sp, #124]
    str w9, [sp, #128]
    str w12, [sp, #132]
    cmp w7, w8
    b.ge .Llimb_done
    cmp w9, w12
    b.ge .Llimb_done

    mov w17, #255
    ldr w9, [sp, #128]
.Llimb_row:
    ldr w12, [sp, #132]
    cmp w9, w12
    b.ge .Llimb_done
    ldr w7, [sp, #120]
    mov w0, #W
    mul w0, w9, w0
    add w0, w0, w7
    lsl w0, w0, #2
    adrp x8, framebuf@PAGE
    add  x8, x8, framebuf@PAGEOFF
    add  x8, x8, x0
    ldr w6, [sp, #124]
    sub w6, w6, w7
    lsl w6, w6, #2
    add x6, x8, x6               // row end pointer
.Llimb_px:
    sub w10, w7, w19             // px
    sub w11, w9, w20             // py
    mul w12, w10, w21
    madd w12, w11, w22, w12      // t = p.d
    cmp w12, #0
    csel w12, w12, wzr, gt
    cmp w12, w23
    csel w12, w12, w23, lt
    mul w13, w10, w23
    mul w14, w12, w21
    sub w13, w13, w14            // nx*len2-ish
    mul w14, w11, w23
    mul w15, w12, w22
    sub w14, w14, w15            // ny
    smull x0, w13, w13
    smaddl x0, w14, w14, x0      // d2 * len2^2
    cmp x0, x26
    b.ge .Llimb_skip
    sub x2, x26, x0
    lsl x2, x2, #16
    udiv x2, x2, x26             // q 0..65536
    cbnz w25, .Llimb_halo_px

    lsr w3, w2, #8               // shade
    mul w4, w3, w3
    lsr w4, w4, #8               // sharper highlight
    cmp w4, w17
    csel w4, w4, w17, ls
    lsr w15, w2, #4              // alpha (AA edge)
    cmp w15, w17
    csel w15, w15, w17, ls

    ldr w5, [sp, #96]
    ldr w0, [sp, #100]
    mul w0, w0, w4
    lsr w0, w0, #8
    add w5, w5, w0               // src r
    ldr w0, [sp, #104]
    ldr w1, [sp, #108]
    mul w1, w1, w4
    lsr w1, w1, #8
    add w0, w0, w1               // src g
    ldr w1, [sp, #112]
    ldr w2, [sp, #116]
    mul w2, w2, w4
    lsr w2, w2, #8
    add w1, w1, w2               // src b

    sub w16, w17, w15
    ldr w3, [x8]
    and w4, w3, #0xFF
    mul w4, w4, w16
    mul w5, w5, w15
    add w4, w4, w5
    lsr w4, w4, #8
    ubfx w5, w3, #8, #8
    mul w5, w5, w16
    mul w0, w0, w15
    add w5, w5, w0
    lsr w5, w5, #8
    ubfx w0, w3, #16, #8
    mul w0, w0, w16
    mul w1, w1, w15
    add w0, w0, w1
    lsr w0, w0, #8
    orr w4, w4, w5, lsl #8
    orr w4, w4, w0, lsl #16
    orr w4, w4, #0xFF000000
    str w4, [x8]
    b .Llimb_skip

.Llimb_halo_px:
    lsr w15, w2, #6
    cmp w15, w17
    csel w15, w15, w17, ls
    ldr w3, [x8]
    ldr w4, [sp, #96]
    mul w4, w4, w15
    lsr w4, w4, #8
    and w5, w3, #0xFF
    add w5, w5, w4
    cmp w5, w17
    csel w5, w5, w17, ls
    ldr w4, [sp, #104]
    mul w4, w4, w15
    lsr w4, w4, #8
    ubfx w0, w3, #8, #8
    add w0, w0, w4
    cmp w0, w17
    csel w0, w0, w17, ls
    ldr w4, [sp, #112]
    mul w4, w4, w15
    lsr w4, w4, #8
    ubfx w1, w3, #16, #8
    add w1, w1, w4
    cmp w1, w17
    csel w1, w1, w17, ls
    orr w5, w5, w0, lsl #8
    orr w5, w5, w1, lsl #16
    orr w5, w5, #0xFF000000
    str w5, [x8]

.Llimb_skip:
    add x8, x8, #4
    add w7, w7, #1
    cmp x8, x6
    b.ne .Llimb_px
    add w9, w9, #1
    b .Llimb_row
.Llimb_degenerate:
    // zero-length limb: draw a disc
    mov w0, w19
    mov w1, w20
    mov w2, w24
    ldr w3, =0x101010
    ldr w4, =0x808080
    bl shade_disc
    b .Llimb_done
.Llimb_done:
    ldp x27, x28, [sp, #80]
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #192
    ret

// =============================================================== sparks =====
render_sparks:
    stp x29, x30, [sp, #-112]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    adrp x9, hand_pos@PAGE
    add  x9, x9, hand_pos@PAGEOFF
    ldr  w22, [x9]               // hand x
    ldr  w23, [x9, #4]           // hand y
    mov w19, #0
.Lsp_loop:
    cmp w19, #26
    b.ge .Lsp_done
    mov w0, #11
    mul w0, w19, w0
    add w0, w0, w20              // frame + i*11
    mov w1, #30
    sdiv w2, w0, w1              // spawn id
    msub w3, w2, w1, w0          // life 0..29
    mov w4, #7919
    mul w4, w19, w4
    mov w5, #32749
    madd w4, w2, w5, w4
    and w4, w4, #0xFFFF

    lsr w5, w4, #3
    and w5, w5, #63
    sub w5, w5, #32              // vx
    lsr w6, w4, #9
    and w6, w6, #63
    sub w6, w6, #52              // vy
    mov w7, #20
    mul w5, w5, w3
    sdiv w5, w5, w7
    add w5, w5, w22              // x
    mul w6, w6, w3
    sdiv w6, w6, w7
    add w6, w6, w23              // y
    mov w7, #12
    mul w8, w3, w3
    sdiv w8, w8, w7
    add w6, w6, w8               // gravity

    mov w7, #10
    sdiv w7, w3, w7
    mov w2, #4
    sub w2, w2, w7               // radius 1..4
    cmp w2, #2
    csel w2, w2, wzr, gt
    cmp w2, #2
    b.le 1f
    mov w0, w5
    mov w1, w6
    ldr w3, =0x005AB4FF
    mov w4, #210
    bl disc_add
1:  mov w0, w5
    mov w1, w6
    mov w2, #2
    ldr w3, =0xAADCFF
    mov w4, #200
    bl disc_add

    add w19, w19, #1
    b .Lsp_loop
.Lsp_done:
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #112
    ret

// ================================================================== HUD =====
render_hud:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x19, x20, [sp, #16]

    mov w9, #0xB45A
    movk w9, #0xD2, lsl #16
    mov w19, w9

    mov w0, #18
    mov w1, #18
    mov w2, #54
    mov w3, #2
    mov w4, w19
    bl rect_fill
    mov w0, #18
    mov w1, #18
    mov w2, #2
    mov w3, #40
    mov w4, w19
    bl rect_fill

    mov w0, #(W-72)
    mov w1, #18
    mov w2, #54
    mov w3, #2
    mov w4, w19
    bl rect_fill
    mov w0, #(W-20)
    mov w1, #18
    mov w2, #2
    mov w3, #40
    mov w4, w19
    bl rect_fill

    mov w0, #18
    mov w1, #(H-20)
    mov w2, #54
    mov w3, #2
    mov w4, w19
    bl rect_fill
    mov w0, #18
    mov w1, #(H-58)
    mov w2, #2
    mov w3, #40
    mov w4, w19
    bl rect_fill

    mov w0, #(W-72)
    mov w1, #(H-20)
    mov w2, #54
    mov w3, #2
    mov w4, w19
    bl rect_fill
    mov w0, #(W-20)
    mov w1, #(H-58)
    mov w2, #2
    mov w3, #40
    mov w4, w19
    bl rect_fill

    // ---- title: additive glow in 4 directions, then the core ----
    mov w21, #0
.Lhud_glow:
    adrp x0, txt_title@PAGE
    add  x0, x0, txt_title@PAGEOFF
    mov w1, #56
    mov w2, #412
    mov w3, #8
    mov w4, #1
    ldr w5, =0x281028
    cmp w21, #0
    b.ne 2f
    sub w1, w1, #5
    b 3f
2:  cmp w21, #1
    b.ne 4f
    add w1, w1, #5
    b 3f
4:  cmp w21, #2
    b.ne 5f
    sub w2, w2, #5
    b 3f
5:  add w2, w2, #5
3:  bl draw_text
    add w21, w21, #1
    cmp w21, #4
    b.ne .Lhud_glow

    adrp x0, txt_title@PAGE
    add  x0, x0, txt_title@PAGEOFF
    mov w1, #56
    mov w2, #412
    mov w3, #8
    mov w4, #0
    ldr w5, =0xFFF8EB
    bl draw_text

    // subtitle
    adrp x0, txt_sub@PAGE
    add  x0, x0, txt_sub@PAGEOFF
    mov w1, #60
    mov w2, #490
    mov w3, #3
    mov w4, #0
    ldr w5, =0x00D278FF
    bl draw_text

    // upper-left line
    adrp x0, txt_left@PAGE
    add  x0, x0, txt_left@PAGEOFF
    mov w1, #84
    mov w2, #22
    mov w3, #2
    mov w4, #0
    ldr w5, =0xFFE8A8
    bl draw_text

    // frame counter
    adrp x0, txt_frame@PAGE
    add  x0, x0, txt_frame@PAGEOFF
    mov w1, w20
    bl fmt_frame
    adrp x0, txt_frame@PAGE
    add  x0, x0, txt_frame@PAGEOFF
    mov w1, #(W-216)
    mov w2, #22
    mov w3, #2
    mov w4, #0
    ldr w5, =0xF5D28C
    bl draw_text

    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #96
    ret

// fmt_frame(x0 = buf, w1 = frame)
fmt_frame:
    mov w2, #0x5246
    movk w2, #0x4D, lsl #16      // "FRM"
    str w2, [x0]
    mov w2, #' '
    strb w2, [x0, #3]
    mov w9, #1000
    sdiv w10, w1, w9
    msub w1, w10, w9, w1
    add w10, w10, #'0'
    strb w10, [x0, #4]
    mov w9, #100
    sdiv w10, w1, w9
    msub w1, w10, w9, w1
    add w10, w10, #'0'
    strb w10, [x0, #5]
    mov w9, #10
    sdiv w10, w1, w9
    msub w1, w10, w9, w1
    add w10, w10, #'0'
    strb w10, [x0, #6]
    add w1, w1, #'0'
    strb w1, [x0, #7]
    strb wzr, [x0, #8]
    ret

// =============================================================== text =======
// draw_text(x0=str, w1=x, w2=y, w3=scale, w4=mode 0=set 1=add, w5=colour)
draw_text:
    stp x29, x30, [sp, #-128]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov x19, x0
    mov w20, w1
    mov w21, w2
    mov w22, w3
    mov w23, w4
    mov w24, w5
.Ltx_char:
    ldrb w9, [x19], #1
    cbz w9, .Ltx_done
    sub w9, w9, #32
    cmp w9, #95
    b.lo 1f
    mov w9, #0
1:  adrp x10, font5x7@PAGE
    add  x10, x10, font5x7@PAGEOFF
    mov w11, #5
    mul w11, w9, w11
    add  x10, x10, x11
    str x10, [sp, #80]
    str wzr, [sp, #88]           // column
.Ltx_col:
    ldr w9, [sp, #88]
    cmp w9, #5
    b.ge .Ltx_adv
    ldr x10, [sp, #80]
    ldrb w12, [x10], #1
    str x10, [sp, #80]
    str w12, [sp, #92]           // bits
    str wzr, [sp, #96]           // row
.Ltx_row:
    ldr w13, [sp, #96]
    cmp w13, #7
    b.ge .Ltx_next_col
    ldr w12, [sp, #92]
    mov w14, #1
    lsl w14, w14, w13
    tst w12, w14
    b.eq .Ltx_row_next
    ldr w9, [sp, #88]
    mov w0, #6
    mul w0, w9, w22
    add w0, w0, w20
    mul w1, w13, w22
    add w1, w1, w21
    mov w2, w22
    mov w3, w22
    mov w4, w24
    cbnz w23, .Ltx_add
    bl rect_fill
    b .Ltx_row_next
.Ltx_add:
    bl rect_add
.Ltx_row_next:
    ldr w13, [sp, #96]
    add w13, w13, #1
    str w13, [sp, #96]
    b .Ltx_row
.Ltx_next_col:
    ldr w9, [sp, #88]
    add w9, w9, #1
    str w9, [sp, #88]
    b .Ltx_col
.Ltx_adv:
    mov w9, #6
    mul w9, w9, w22
    add w20, w20, w9
    b .Ltx_char
.Ltx_done:
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #128
    ret

// ========================================================== primitives ======
// rect_fill(w0=x, w1=y, w2=w, w3=h, w4=colour)
rect_fill:
    cbz w2, 9f
    cbz w3, 9f
    cmp w0, #0
    b.ge 1f
    add w2, w2, w0
    mov w0, #0
1:  cmp w2, #0
    b.le 9f
    mov w5, w0
    add w5, w5, w2
    mov w6, #W
    cmp w5, w6
    b.le 2f
    sub w2, w6, w0
2:  cmp w2, #0
    b.le 9f
    cmp w1, #0
    b.ge 3f
    add w3, w3, w1
    mov w1, #0
3:  cmp w3, #0
    b.le 9f
    mov w5, w1
    add w5, w5, w3
    mov w6, #H
    cmp w5, w6
    b.le 4f
    sub w3, w6, w1
    cmp w3, #0
    b.le 9f
4:  mov w6, #W
    mul w6, w1, w6
    add w6, w6, w0
    lsl w6, w6, #2
    adrp x7, framebuf@PAGE
    add  x7, x7, framebuf@PAGEOFF
    add  x7, x7, x6
5:  mov x8, x7
    mov w9, w2
6:  str w4, [x8], #4
    subs w9, w9, #1
    b.ne 6b
    add x7, x7, #STRIDE
    subs w3, w3, #1
    b.ne 5b
9:  ret

// rect_add(w0=x, w1=y, w2=w, w3=h, w4=colour)
rect_add:
    cbz w2, 9f
    cbz w3, 9f
    cmp w0, #0
    b.ge 1f
    add w2, w2, w0
    mov w0, #0
1:  cmp w2, #0
    b.le 9f
    mov w5, w0
    add w5, w5, w2
    mov w6, #W
    cmp w5, w6
    b.le 2f
    sub w2, w6, w0
2:  cmp w2, #0
    b.le 9f
    cmp w1, #0
    b.ge 3f
    add w3, w3, w1
    mov w1, #0
3:  cmp w3, #0
    b.le 9f
    mov w5, w1
    add w5, w5, w3
    mov w6, #H
    cmp w5, w6
    b.le 4f
    sub w3, w6, w1
    cmp w3, #0
    b.le 9f
4:  mov w6, #W
    mul w6, w1, w6
    add w6, w6, w0
    lsl w6, w6, #2
    adrp x7, framebuf@PAGE
    add  x7, x7, framebuf@PAGEOFF
    add  x7, x7, x6
    and w10, w4, #0xFF
    ubfx w11, w4, #8, #8
    ubfx w12, w4, #16, #8
    mov w15, #255
5:  mov x8, x7
    mov w9, w2
6:  ldr w13, [x8]
    and w14, w13, #0xFF
    add w14, w14, w10
    cmp w14, w15
    csel w14, w14, w15, ls
    ubfx w16, w13, #8, #8
    add w16, w16, w11
    cmp w16, w15
    csel w16, w16, w15, ls
    ubfx w17, w13, #16, #8
    add w17, w17, w12
    cmp w17, w15
    csel w17, w17, w15, ls
    orr w13, w14, w16, lsl #8
    orr w13, w13, w17, lsl #16
    orr w13, w13, #0xFF000000
    str w13, [x8], #4
    subs w9, w9, #1
    b.ne 6b
    add x7, x7, #STRIDE
    subs w3, w3, #1
    b.ne 5b
9:  ret

// isqrt(w0) -> w0
isqrt:
    scvtf d0, w0
    fsqrt d0, d0
    fcvtzs w0, d0
    ret

// sin_q(w0 = turns Q16) -> w0 = sin * 32767
sin_q:
    lsr w0, w0, #6
    and w0, w0, #1023
    adrp x9, sintab@PAGE
    add  x9, x9, sintab@PAGEOFF
    lsl w0, w0, #1
    add x9, x9, x0
    ldrsh w0, [x9]
    ret

// ======================================================= shaded disc =======
// shade_disc(w0=cx,w1=cy,w2=r,w3=dark,w4=lit)
shade_disc:
    cmp w2, #2
    b.ge 1f
    cmp w2, #1
    b.lt .Lsd_ret
    mov w2, #2
1:
    stp x29, x30, [sp, #-176]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]
    str w0, [sp, #96]
    str w1, [sp, #100]
    mul w5, w2, w2
    str w5, [sp, #104]           // r2
    mov x6, #65536
    lsl x6, x6, #16
    udiv x6, x6, x5
    str w6, [sp, #108]           // rec

    sub w7, w0, w2
    add w8, w0, w2
    sub w9, w1, w2
    add w10, w1, w2
    cmp w7, #0
    csel w7, w7, wzr, gt
    mov w11, #W
    cmp w8, w11
    csel w8, w8, w11, lt
    cmp w9, #0
    csel w9, w9, wzr, gt
    mov w11, #H
    cmp w10, w11
    csel w10, w10, w11, lt
    str w7, [sp, #112]
    str w8, [sp, #116]
    str w9, [sp, #120]
    str w10, [sp, #124]
    cmp w7, w8
    b.ge .Lsd_end
    cmp w9, w10
    b.ge .Lsd_end

    // ramp = dark + (lit-dark)*shade
    and w12, w3, #0xFF
    str w12, [sp, #128]
    and w13, w4, #0xFF
    sub w13, w13, w12
    str w13, [sp, #132]
    ubfx w12, w3, #8, #8
    str w12, [sp, #136]
    ubfx w13, w4, #8, #8
    sub w13, w13, w12
    str w13, [sp, #140]
    ubfx w12, w3, #16, #8
    str w12, [sp, #144]
    ubfx w13, w4, #16, #8
    sub w13, w13, w12
    str w13, [sp, #148]

    ldr w11, [sp, #96]
    ldr w12, [sp, #100]
    ldr w13, [sp, #104]
    ldr w14, [sp, #108]
    ldr w9, [sp, #120]
.Lsd_row:
    ldr w10, [sp, #124]
    cmp w9, w10
    b.ge .Lsd_end
    sub w15, w9, w12
    mul w15, w15, w15            // dy2
    ldr w7, [sp, #112]
    mov w6, #W
    mul w6, w9, w6
    add w6, w6, w7
    lsl w6, w6, #2
    adrp x0, framebuf@PAGE
    add  x0, x0, framebuf@PAGEOFF
    add  x8, x0, x6
    ldr w10, [sp, #116]
    sub w10, w10, w7             // count
.Lsd_col:
    sub w0, w7, w11
    mul w0, w0, w0
    add w0, w0, w15
    cmp w0, w13
    b.ge .Lsd_skip
    sub w0, w13, w0
    mul w0, w0, w14
    lsr w0, w0, #16              // q
    lsr w1, w0, #8               // shade
    mov w2, #255
    cmp w1, w2
    csel w1, w1, w2, ls
    lsr w3, w0, #6               // alpha
    cmp w3, w2
    csel w3, w3, w2, ls

    ldr w4, [sp, #128]
    ldr w5, [sp, #132]
    mul w5, w5, w1
    lsr w5, w5, #8
    add w4, w4, w5               // src r
    ldr w5, [sp, #136]
    ldr w0, [sp, #140]
    mul w0, w0, w1
    lsr w0, w0, #8
    add w5, w5, w0               // src g
    ldr w16, [sp, #144]
    ldr w0, [sp, #148]
    mul w0, w0, w1
    lsr w0, w0, #8
    add w16, w16, w0             // src b

    sub w17, w2, w3              // 255-a
    ldr w0, [x8]
    and w10, w0, #0xFF
    mul w10, w10, w17
    mul w4, w4, w3
    add w10, w10, w4
    lsr w10, w10, #8
    ubfx w4, w0, #8, #8
    mul w4, w4, w17
    mul w5, w5, w3
    add w4, w4, w5
    lsr w4, w4, #8
    ubfx w5, w0, #16, #8
    mul w5, w5, w17
    mul w16, w16, w3
    add w5, w5, w16
    lsr w5, w5, #8
    orr w10, w10, w4, lsl #8
    orr w10, w10, w5, lsl #16
    orr w10, w10, #0xFF000000
    str w10, [x8]

.Lsd_skip:
    add x8, x8, #4
    add w7, w7, #1
    ldr w10, [sp, #116]
    sub w10, w10, w7
    cmp w10, #0
    b.gt .Lsd_col
    add w9, w9, #1
    b .Lsd_row
.Lsd_end:
    ldp x27, x28, [sp, #80]
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #176
.Lsd_ret:
    ret

// disc_add(w0=cx,w1=cy,w2=r,w3=colour,w4=intensity)
disc_add:
    cmp w2, #2
    b.ge 1f
    cmp w2, #1
    b.lt 9f
    mov w2, #2
1:
    stp x29, x30, [sp, #-128]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str w0, [sp, #32]
    str w1, [sp, #36]
    str w3, [sp, #40]
    str w4, [sp, #44]
    mul w5, w2, w2
    str w5, [sp, #48]
    mov x6, #65536
    lsl x6, x6, #16
    udiv x6, x6, x5
    str w6, [sp, #52]

    sub w7, w0, w2
    add w8, w0, w2
    sub w9, w1, w2
    add w10, w1, w2
    cmp w7, #0
    csel w7, w7, wzr, gt
    mov w11, #W
    cmp w8, w11
    csel w8, w8, w11, lt
    cmp w9, #0
    csel w9, w9, wzr, gt
    mov w11, #H
    cmp w10, w11
    csel w10, w10, w11, lt
    cmp w7, w8
    b.ge 8f
    cmp w9, w10
    b.ge 8f
    str w7, [sp, #56]
    str w8, [sp, #60]
    str w9, [sp, #64]
    str w10, [sp, #68]

    ldr w3, [sp, #40]
    and w11, w3, #0xFF
    str w11, [sp, #72]
    ubfx w11, w3, #8, #8
    str w11, [sp, #76]
    ubfx w11, w3, #16, #8
    str w11, [sp, #80]
    ldr w11, [sp, #44]

    ldr w9, [sp, #64]
.Lda_row:
    ldr w10, [sp, #68]
    cmp w9, w10
    b.ge 8f
    ldr w12, [sp, #36]
    sub w15, w9, w12
    mul w15, w15, w15
    ldr w7, [sp, #56]
    mov w6, #W
    mul w6, w9, w6
    add w6, w6, w7
    lsl w6, w6, #2
    adrp x0, framebuf@PAGE
    add  x0, x0, framebuf@PAGEOFF
    add  x8, x0, x6
    ldr w10, [sp, #60]
    sub w10, w10, w7
.Lda_col:
    ldr w12, [sp, #32]
    sub w0, w7, w12
    mul w0, w0, w0
    add w0, w0, w15
    ldr w13, [sp, #48]
    cmp w0, w13
    b.ge .Lda_skip
    sub w0, w13, w0
    ldr w14, [sp, #52]
    mul w0, w0, w14
    lsr w0, w0, #16
    lsr w0, w0, #6
    mov w2, #255
    cmp w0, w2
    csel w0, w0, w2, ls
    mul w0, w0, w11
    lsr w0, w0, #8

    ldr w4, [x8]
    ldr w16, [sp, #72]
    mul w16, w16, w0
    lsr w16, w16, #8
    and w5, w4, #0xFF
    add w5, w5, w16
    cmp w5, w2
    csel w5, w5, w2, ls
    ldr w16, [sp, #76]
    mul w16, w16, w0
    lsr w16, w16, #8
    ubfx w3, w4, #8, #8
    add w3, w3, w16
    cmp w3, w2
    csel w3, w3, w2, ls
    ldr w16, [sp, #80]
    mul w16, w16, w0
    lsr w16, w16, #8
    ubfx w1, w4, #16, #8
    add w1, w1, w16
    cmp w1, w2
    csel w1, w1, w2, ls
    orr w5, w5, w3, lsl #8
    orr w5, w5, w1, lsl #16
    orr w5, w5, #0xFF000000
    str w5, [x8]
.Lda_skip:
    add x8, x8, #4
    add w7, w7, #1
    ldr w10, [sp, #60]
    sub w10, w10, w7
    cmp w10, #0
    b.gt .Lda_col
    add w9, w9, #1
    b .Lda_row
8:  ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #128
9:  ret

// =============================================================== data =======
    .section __TEXT,__const
msg_usage:
    .ascii "usage: robotics <out|-> <start> <count>\n"
    .set msg_usage_len, . - msg_usage

txt_title:  .asciz "ASSEMBLY"
txt_sub:    .asciz "ROBOTICS // ARM64"
txt_left:   .asciz "PURE ASM // 186M PIXELS"

    .p2align 3
crate_x:
    .double -2.60
    .double  1.20
    .double  2.90
    .double -0.60
    .double  2.00
    .double -3.10

    .section __DATA,__bss
    .p2align 4
framebuf:
    .space W*H*4
hand_pos:
    .space 8
txt_frame:
    .space 16

    .section __TEXT,__const
    .p2align 3
sintab:
    .include "assets_sintab.inc"
font5x7:
    .include "assets_font.inc"
