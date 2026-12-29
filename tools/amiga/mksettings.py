#!/usr/bin/env python3
"""Make a small AmigaDOS program that sends settings to the A1200 HDMI board.

The board is write-only: the program writes the unlock word $A1C0 and then one
{index, value} word to chip register $DFF1F0 for each setting byte, and ends
with the commit word. Run it from the Shell or from S:User-Startup. The byte
map is in rtl/cfg/cfg_regs.v.

Example:  python3 mksettings.py --mode 2 --wide -o SetHDMI
          (copy SetHDMI to the Amiga, then type SetHDMI)

Only the settings named on the command line are sent, except the flags byte:
naming any flag sends the whole byte, with the flags not named set to off.

NOT TESTED on an Amiga or an emulator. The 68000 code is hand-assembled (no
assembler was available); the listing is in CODE below.
"""
import argparse
import struct

MAGIC = 0xA1C0

# offset  code            instruction
#   0     41FA 0018       lea     table(pc),a0
#   4     43F9 00DF F1F0  lea     $DFF1F0,a1
#  10     3018            move.w  (a0)+,d0        ; number of words - 1
#  12     32BC A1C0  loop: move.w  #$A1C0,(a1)     ; unlock
#  16     3298            move.w  (a0)+,(a1)      ; {index, value}
#  18     51C8 FFF8       dbra    d0,loop
#  22     7000            moveq   #0,d0           ; return code 0
#  24     4E75            rts
#  26               table: dc.w    n-1, word, word, ...
CODE = bytes.fromhex('41FA0018' '43F900DFF1F0' '3018' '32BCA1C0' '3298' '51C8FFF8' '7000' '4E75')
assert len(CODE) == 26


def words(a):
    w = []

    def put(index, value):
        w.append((index << 8) | (value & 0xFF))

    def rng(name, v, lo, hi):
        if not lo <= v <= hi:
            raise SystemExit('%s must be %d to %d' % (name, lo, hi))

    if a.defaults:
        put(0xFE, 0xA5)
    if a.mode is not None:
        rng('--mode', a.mode, 0, 5)
        put(0x00, a.mode)
    if a.rga_tap is not None or a.dat_tap is not None:
        if a.rga_tap is None or a.dat_tap is None:
            raise SystemExit('--rga-tap and --dat-tap share one byte: give both')
        rng('--rga-tap', a.rga_tap, 0, 15)
        rng('--dat-tap', a.dat_tap, 0, 15)
        put(0x01, (a.dat_tap << 4) | a.rga_tap)
    for name, v, idx, hi in (('--h-start', a.h_start, 0x02, 2047), ('--h-width', a.h_width, 0x04, 2047),
                             ('--v-start', a.v_start, 0x06, 1023), ('--v-rows', a.v_rows, 0x08, 1023),
                             ('--lock-phase', a.lock_phase, 0x0B, 65535)):
        if v is not None:
            rng(name, v, 0, hi)
            put(idx, v & 0xFF)
            put(idx + 1, v >> 8)
    if a.field_swap or a.force_prog or a.wide or a.dvi or a.audio_adc or a.blank_inv or a.no_flags:
        put(0x0A, a.field_swap | a.force_prog << 1 | a.wide << 2 | a.dvi << 3 | a.audio_adc << 4 | a.blank_inv << 5)
    if a.cap_phase is not None:
        rng('--cap-phase', a.cap_phase, 0, 15)
        put(0x0D, a.cap_phase)
    if not w:
        raise SystemExit('no settings given')
    put(0xFF, 0x5A)     # commit
    return w


def hunk_exe(w):
    code = CODE + struct.pack('>H', len(w) - 1) + b''.join(struct.pack('>H', x) for x in w)
    code += b'\0' * (-len(code) % 4)
    n = len(code) // 4
    return (struct.pack('>6L', 0x3F3, 0, 1, 0, 0, n)      # HUNK_HEADER: one hunk
            + struct.pack('>2L', 0x3E9, n) + code         # HUNK_CODE
            + struct.pack('>L', 0x3F2))                   # HUNK_END


def main():
    p = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    p.add_argument('-o', '--output', default='SetHDMI')
    p.add_argument('--defaults', action='store_true', help='start from the power-on defaults')
    p.add_argument('--mode', type=int, help='0/1 = 576p/480p, 2/3 = 720p50/60, 4/5 = 1080p50/60')
    p.add_argument('--rga-tap', type=int)
    p.add_argument('--dat-tap', type=int)
    p.add_argument('--h-start', type=int)
    p.add_argument('--h-width', type=int)
    p.add_argument('--v-start', type=int)
    p.add_argument('--v-rows', type=int)
    p.add_argument('--lock-phase', type=int, help='units of 32 clk28 ticks')
    p.add_argument('--cap-phase', type=int, help='capture clock phase, 22.5 degree steps')
    for f in ('field-swap', 'force-prog', 'wide', 'dvi', 'audio-adc', 'blank-inv'):
        p.add_argument('--' + f, action='store_true')
    p.add_argument('--no-flags', action='store_true', help='send the flags byte with every flag off')
    a = p.parse_args()
    w = words(a)
    with open(a.output, 'wb') as f:
        f.write(hunk_exe(w))
    print('%s: %d setting words' % (a.output, len(w)), ' '.join('%04X' % x for x in w))


if __name__ == '__main__':
    main()
