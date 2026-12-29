"""Catalogue of the passives and small parts used by the capture files: (manufacturer, MPN, LCSC number).
Numbers are from the offline JLC/LCSC parts database (~/tools/jlc-parts-db, queried by MPN only); stock figures in
docs/SCHEMATIC_NOTES.md are from the same snapshot. Resistors: 0402 thick film, 1 % (E24 or E96 value where the data
sheet needs it), UNI-ROYAL 0402WGF series."""

R0402 = 'Resistor_SMD:R_0402_1005Metric'
R0603 = 'Resistor_SMD:R_0603_1608Metric'
C0402 = 'Capacitor_SMD:C_0402_1005Metric'
C0603 = 'Capacitor_SMD:C_0603_1608Metric'
C0805 = 'Capacitor_SMD:C_0805_2012Metric'
L0603 = 'Inductor_SMD:L_0603_1608Metric'
L0805 = 'Inductor_SMD:L_0805_2012Metric'

RES = {
    '0': ('UNI-ROYAL', '0402WGJ0000TCE', 'C21376'), '33': ('UNI-ROYAL', '0402WGF330JTCE', 'C25105'),
    '100': ('UNI-ROYAL', '0402WGF1000TCE', 'C25076'), '887': ('UNI-ROYAL', '0402WGF8870TCE', 'C474137'),
    '1k': ('UNI-ROYAL', '0402WGF1001TCE', 'C11702'), '2k': ('UNI-ROYAL', '0402WGF2001TCE', 'C4109'),
    '4.7k': ('UNI-ROYAL', '0402WGF4701TCE', 'C25900'), '10k': ('UNI-ROYAL', '0402WGF1002TCE', 'C25744'),
    '15k': ('UNI-ROYAL', '0402WGF1502TCE', 'C25756'), '20k': ('UNI-ROYAL', '0402WGF2002TCE', 'C25765'),
    '30k': ('UNI-ROYAL', '0402WGF3002TCE', 'C25776'), '68k': ('UNI-ROYAL', '0402WGF6802TCE', 'C36871'),
    '100k': ('UNI-ROYAL', '0402WGF1003TCE', 'C25741'),
}
# key -> (manufacturer, MPN, LCSC, footprint, text)
CAP = {
    '100n': ('Samsung Electro-Mechanics', 'CL05B104KO5NNNC', 'C1525', C0402, '100 nF X7R 16 V'),
    '100n50': ('YAGEO', 'CC0603KRX7R9BB104', 'C14663', C0603, '100 nF X7R 50 V'),
    '10n': ('Samsung Electro-Mechanics', 'CL05B103KB5NNNC', 'C15195', C0402, '10 nF X7R 50 V'),
    '1n': ('Samsung Electro-Mechanics', 'CL05B102KB5NNNC', 'C14442', C0402, '1 nF X7R 50 V'),
    '4u7': ('Samsung Electro-Mechanics', 'CL10A475KO8NNNC', 'C19666', C0603, '4.7 uF X5R 16 V'),
    '10u25': ('Samsung Electro-Mechanics', 'CL21A106KAYNNNE', 'C15850', C0805, '10 uF X5R 25 V'),
    '10u10': ('Samsung Electro-Mechanics', 'CL10A106KP8NNNC', 'C19702', C0603, '10 uF X5R 10 V'),
    '22u': ('Samsung Electro-Mechanics', 'CL21A226MPQNNNE', 'C29277', C0805, '22 uF X5R 10 V'),
    '1u': ('Samsung Electro-Mechanics', 'CL10A105KB8NNNC', 'C15849', C0603, '1 uF X5R 50 V'),
}
L_2U2 = ('cjiang (Changjiang Microelectronics Tech)', 'FNR4020S2R2MT', 'C167825', 'Inductor_SMD:L_Changjiang_FNR4020S', '2.2 uH 2.8 A (Irms) 3.7 A 52 mohm shielded')
L_10U = ('Sunlord', 'MPH160809S100MT', 'C6807729', L0603, '10 uH 500 mA 360 mohm shielded')
FB_220 = ('Sunlord', 'UPZ2012U221-3R0TF', 'C56066', L0805, '220 ohm @ 100 MHz 3 A 40 mohm')
LED = {'green': ('Lite-On', 'LTST-C191KGKT', 'C125098'), 'yellow': ('Lite-On', 'LTST-C190KSKT', 'C125095'),
       'red': ('Lite-On', 'LTST-C190KRKT', 'C94869')}
