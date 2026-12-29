# ================================================================ 06_clock_audio
# U9 = Si5351A-B-GT (10-MSOP, LCSC C504891) with a 25 MHz crystal Y1; U10 = PCM1808PWR stereo ADC for the fallback audio path.
# Si5351 (Skyworks Si5351-B Rev 1.3, docs/refs/ctrl/Si5351-B_skyworks.pdf): Table 20 pin table p.33; VDD 2.25-3.63 V; VDDO must power
# up before or with VDD (here both on +3V3); I2C pull-ups >= 1 k (R306/R307 on sheet 05); crystal 25 or 27 MHz, internal load
# capacitance 6/8/10 pF set by register 183 (no external load capacitors); one 0.1-1 uF capacitor per VDD/VDDO pin.
# CLK0 (pixel clock) -> FPGA clk_pix_in, CLK1 (12.288 MHz = 256 fs at 48 kHz, from PLLB) -> PCM1808 SCKI, CLK2 (spare) -> FPGA CLK_AUX.
# PCM1808 (TI SLES177B, docs/refs/hw/pcm1808.pdf): VCC 5 V analog, VDD 3.3 V digital; Table 2: MD1 = H, MD0 = H -> master mode 256 fs;
# Table 3: FMT low = I2S 24 bit; control pins "biasing with a 10 k resistor to VDD or GND"; BCK/LRCK are outputs in master mode.
import partdata
SH = '06_clock_audio'

put(SH, 0, 0, Part('U9', 'main:Si5351A', 'Si5351A-B-GT', 'Package_SO:MSOP-10_3x3mm_P0.5mm', {
    1: '+3V3', 2: 'XTAL_A', 3: 'XTAL_B', 4: 'I2C_SCL', 5: 'I2C_SDA', 6: 'CLK2_O', 7: '+3V3', 8: 'GND', 9: 'CLK1_O', 10: 'CLK0_O'}, fields=dict(
    MPN('Skyworks', 'Si5351A-B-GTR'), LCSC='C504891',
    Description='Si5351A I2C programmable clock generator, 3 outputs, 10-MSOP (LCSC C504891, listed as SI5351A-B-GTR). I2C address 0x60')))
put(SH, 0, 0, Part('Y1', 'Device:Crystal_GND24', '25MHz', 'Crystal:Crystal_SMD_3225-4Pin_3.2x2.5mm', {
    1: 'XTAL_A', 2: 'GND', 3: 'XTAL_B', 4: 'GND'}, fields=dict(
    MPN('NDK', 'NX3225SA-25MHz-STD-CSR-6'), LCSC='C448646',
    Description='25 MHz crystal SMD 3.2 x 2.5 mm, terminals 1 and 3 = crystal, 2 and 4 = cover (ground), NDK NX3225SA catalogue. Load 8 pF '
                '(STD-CSR-6 per Arrow, DigiKey, Mouser and LCSC; the JLC listing says 10 pF). The Si5351 internal load (reg 183) is set to 8 pF in ctrl')))
put(SH, 0, 0, cap('C400', '100n', '+3V3', 'GND', 'U9 VDD pin 1 decoupling (data sheet: 0.1-1 uF per VDD/VDDO pin)'))
put(SH, 0, 0, cap('C401', '100n', '+3V3', 'GND', 'U9 VDDO pin 7 decoupling'))
put(SH, 0, 0, res('R400', '33', 'CLK0_O', 'CLK_PIX', 'Si5351 CLK0 series damping to the FPGA pixel clock input (H11)'))
put(SH, 0, 0, res('R401', '33', 'CLK1_O', 'ADC_SCKI', 'Si5351 CLK1 series damping to the PCM1808 SCKI'))
put(SH, 0, 0, res('R402', '33', 'CLK2_O', 'CLK_AUX', 'Si5351 CLK2 series damping to the FPGA auxiliary clock input (K14)'))
put(SH, 0, 0, tp('TP401', 'CLK_PIX', '(pixel clock at the FPGA)'))

# PCM1808
put(SH, 0, 0, Part('U10', 'main:PCM1808', 'PCM1808PWR', 'Package_SO:TSSOP-14_4.4x5mm_P0.65mm', {
    1: 'ADC_VREF', 2: 'GND', 3: '+5V', 4: '+3V3', 5: 'GND', 6: 'ADC_SCKI', 7: 'ADC_LRCK', 8: 'ADC_BCK', 9: 'ADC_DOUT',
    10: 'ADC_MD0', 11: 'ADC_MD1', 12: 'ADC_FMT', 13: 'ADC_VINL', 14: 'ADC_VINR'}, fields=dict(
    MPN('Texas Instruments', 'PCM1808PWR'), LCSC='C55513',
    Description='PCM1808 24-bit stereo ADC, TSSOP-14 (LCSC C55513). Master mode 256 fs (MD1 = MD0 = high), I2S (FMT low), SCKI 12.288 MHz = 48 kHz')))
put(SH, 0, 0, res('R410', '10k', '+3V3', 'ADC_MD0', 'PCM1808 MD0 high: with MD1 high = master mode 256 fs (Table 2); 10 k to VDD as the data sheet suggests'))
put(SH, 0, 0, res('R411', '10k', '+3V3', 'ADC_MD1', 'PCM1808 MD1 high (master mode 256 fs)'))
put(SH, 0, 0, res('R412', '10k', 'ADC_FMT', 'GND', 'PCM1808 FMT low = I2S 24 bit (Table 3)'))
put(SH, 0, 0, cap('C410', '100n50', '+5V', 'GND', 'U10 VCC (5 V analog) 0.1 uF (data sheet 10.1.1: 0.1 uF + 10 uF)'))
put(SH, 0, 0, cap('C411', '10u25', '+5V', 'GND', 'U10 VCC 10 uF'))
put(SH, 0, 0, cap('C412', '100n', '+3V3', 'GND', 'U10 VDD (3.3 V digital) 0.1 uF'))
put(SH, 0, 0, cap('C413', '10u25', '+3V3', 'GND', 'U10 VDD 10 uF'))
put(SH, 0, 0, cap('C414', '100n', 'ADC_VREF', 'GND', 'U10 VREF 0.1 uF (data sheet 10.1.4: 0.1 uF + 10 uF, close to the pin)'))
put(SH, 0, 0, cap('C415', '10u25', 'ADC_VREF', 'GND', 'U10 VREF 10 uF'))
# audio input header J5 and input network (data sheet 8.2.2.4 and 10.1.3: ac coupling 1 uF, optional RC e.g. 1 k + 1000 pF)
put(SH, 0, 0, Part('J5', 'Connector_Generic:Conn_01x03', 'AUDIO_IN', 'Connector_PinHeader_2.54mm:PinHeader_1x03_P2.54mm_Vertical', {
    1: 'AUD_L', 2: 'GND', 3: 'AUD_R'}, fields=dict(MPN('XFCN', 'PZ254V-11-03P'), LCSC='C2937625',
    Description='Fallback audio input header, 2.54 mm: 1 left, 2 ground, 3 right (line level up to 3 Vp-p). Bench only: solder wires to the holes for use with the case closed')))
for ch, side, pin_net in (('L', 1, 'ADC_VINL'), ('R', 3, 'ADC_VINR')):
    base = 420 if ch == 'L' else 430
    put(SH, 0, 0, cap('C%d' % base, '1u', 'AUD_' + ch, 'AUD_%s_C' % ch, 'Input ac coupling, %s channel (data sheet 8.2.2.4: 1 uF, corner 2.7 Hz with the 60 k input)' % ch))
    put(SH, 0, 0, res('R%d' % base, '1k', 'AUD_%s_C' % ch, pin_net, 'Input anti-alias R, %s channel (data sheet 10.1.3: 1 k + 1000 pF)' % ch))
    put(SH, 0, 0, cap('C%d' % (base + 1), '1n', pin_net, 'GND', 'Input anti-alias C, %s channel; corner 1/(2 pi 1k 1n) = 159 kHz' % ch))

S.note(SH, 25.4, 22.86,
       'CLOCKS: Si5351A U9 (I2C address 0x60, pull-ups on sheet 05) with Y1 25 MHz: CLK0 = pixel clock (148.5 MHz for 1080p60) -> FPGA H11; CLK1 = 12.288 MHz (256 fs, 48 kHz) -> PCM1808; CLK2 spare -> FPGA K14. 33 ohm in series at the source. Registers are set by the FPGA controller.\n'
       'AUDIO (fallback path, rev A): PCM1808 in master mode (MD1 = MD0 = high), I2S, 24 bit: BCK, LRCK and DOUT go to the FPGA (balls ADC_BCK, ADC_LRCK, ADC_DOUT); the FPGA can feed them to the ADV7513 I2S input. VCC (pin 3) needs 5 V (data sheet 4.5-5.5 V): +5V.\n'
       'J5: 1 L, 2 GND, 3 R. Full scale 3 Vp-p; input network 1 uF + 1 k + 1 nF per channel.')
