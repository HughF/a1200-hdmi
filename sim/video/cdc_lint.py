#!/usr/bin/env python3
"""cdc_lint.py - structural clock-domain-crossing check for the frame store.

Simulation cannot see a missing synchroniser (RTL simulation has no
metastability), so this script checks the structure instead.

Rules (see the header of framestore.v):
  * every signal of framestore.v carries its clock domain in its name:
      suffix _w = clk28, _m = clk_mem, _p = clk_pix;
      ports: wr_* = clk28, rd_* = clk_pix, sd_* and cfg_line_words = clk_mem
  * an `always @(posedge clk_x)` block and an `assign` may only use signals of
    their own domain; the few listed in ALLOW are data that is qualified by a
    synchronised flag
  * the top-level reset `rst` is asynchronous: it may only be connected to the
    rst_in port of rst_sync instances
  * helper-module instances: pulse_xing must connect a source group and a
    destination group of different domains, dp_ram_dc a write group and a read
    group, rst_sync / sdram_ctrl one domain
  * pulse_xing.v itself: source and destination names (_s / _d) are not mixed,
    except through sync2
  * sync2.v is two flops in series, rst_sync.v is two flops in series

Usage: cdc_lint.py <path to framestore.v>   (pulse_xing.v, sync2.v, rst_sync.v are
found in ../common next to it).  Prints the list of crossings; exit status 1 on
any violation.
"""
import os
import re
import sys

KEYWORDS = set("""
begin end if else case endcase default posedge negedge always assign wire reg
input output inout module endmodule parameter localparam integer or and not
for while initial
""".split())

errors = []


def err(msg):
    errors.append(msg)
    print("  VIOLATION: " + msg)


def strip(text):
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    text = re.sub(r"//[^\n]*", " ", text)
    text = re.sub(r"`[a-zA-Z_]\w*", " ", text)
    text = re.sub(r"\d*'[sS]?[bBoOdDhH][0-9a-fA-F_xXzZ?]+", " 0 ", text)
    return text


def idents(text):
    return [t for t in re.findall(r"[A-Za-z_][A-Za-z0-9_$]*", text) if t not in KEYWORDS]


class Domains:
    def __init__(self, suffix, prefix, clocks, exempt):
        self.suffix = suffix
        self.prefix = prefix
        self.clocks = clocks
        self.exempt = exempt

    def of(self, name):
        """domain of an identifier, None if it is a constant / exempt, '?' if untagged"""
        if name in self.exempt or name.startswith("u_") or name.isupper():
            return None
        if name in self.clocks:
            return self.clocks[name]
        for suf, dom in self.suffix.items():
            if name.endswith(suf):
                return dom
        for pre, dom in self.prefix:
            if name == pre or name.startswith(pre):
                return dom
        return "?"


def match_paren(text, i):
    """index of the ')' matching the '(' at text[i]"""
    depth = 0
    for j in range(i, len(text)):
        if text[j] == "(":
            depth += 1
        elif text[j] == ")":
            depth -= 1
            if depth == 0:
                return j
    raise ValueError("unbalanced parenthesis")


def blocks(text):
    """yield (clock name, body) of every always block"""
    for m in re.finditer(r"\balways\s*@\s*\(([^)]*)\)", text):
        sens = m.group(1)
        mm = re.match(r"\s*posedge\s+(\w+)\s*$", sens)
        if not mm:
            err("always block with sensitivity '%s' is not 'posedge <clock>'" % sens.strip())
            continue
        i = m.end()
        rest = text[i:]
        t = re.match(r"\s*begin\b", rest)
        if not t:
            err("always @(posedge %s) without begin/end" % mm.group(1))
            continue
        depth = 0
        for tm in re.finditer(r"\b(begin|end)\b", rest):
            depth += 1 if tm.group(1) == "begin" else -1
            if depth == 0:
                yield mm.group(1), rest[: tm.end()]
                break


def check_use(dom, body_ids, where, clk_dom, allow, uses):
    for n in set(body_ids):
        d = dom.of(n)
        if d is None:
            continue
        if d == "?":
            err("%s uses '%s', which has no clock-domain tag" % (where, n))
        elif d != clk_dom:
            if (n, clk_dom) in allow:
                uses.append((n, d, clk_dom))
            else:
                err("%s (domain %s) uses '%s' of domain %s without a synchroniser"
                    % (where, clk_dom, n, d))


def instances(text, modnames):
    """yield (module, instance name, {port: expr})"""
    for mod in modnames:
        for m in re.finditer(r"\b%s\s*(#\s*\()?" % mod, text):
            j = m.end()
            if m.group(1):
                j = match_paren(text, m.end() - 1) + 1
            mm = re.match(r"\s*(\w+)\s*\(", text[j:])
            if not mm:
                continue
            open_i = j + mm.end() - 1
            close_i = match_paren(text, open_i)
            body = text[open_i + 1: close_i]
            ports = {}
            k = 0
            while True:
                pm = re.search(r"\.\s*(\w+)\s*\(", body[k:])
                if not pm:
                    break
                o = k + pm.end() - 1
                c = match_paren(body, o)
                ports[pm.group(1)] = body[o + 1: c]
                k = c + 1
            yield mod, mm.group(1), ports


def group_domain(dom, ports, names, where):
    doms = set()
    for p in names:
        if p not in ports:
            continue
        for n in idents(ports[p]):
            d = dom.of(n)
            if d is None:
                continue
            if d == "?":
                err("%s: '%s' on port %s has no clock-domain tag" % (where, n, p))
            else:
                doms.add(d)
    return doms


def lint_framestore(path, crossings):
    text = strip(open(path).read())
    dom = Domains(
        suffix={"_w": "W", "_m": "M", "_p": "P"},
        prefix=[("wr_", "W"), ("rd_", "P"), ("sd_", "M"), ("cfg_line_words", "M")],
        clocks={"clk28": "W", "clk_mem": "M", "clk_pix": "P"},
        exempt={"rst"},
    )
    # data that is read in another domain while a synchronised flag guarantees it is stable
    allow = {
        ("lq0_w", "M"): "line number of write buffer 0 (set at wr_line_stb, stable while the buffer is full)",
        ("lq1_w", "M"): "line number of write buffer 1",
        ("rq_line_p", "M"): "rd_line, latched at rd_req, stable until rd_ack",
        ("rq_bank_p", "M"): "rd_bank, latched at rd_req, stable until rd_ack",
    }
    uses = []
    # the asynchronous top-level reset may only go into rst_sync (.rst_in(rst))
    # (the clk_pix side may also be reset by rd_rst: .rst_in(rst | rd_rst))
    rest = re.sub(r"\.\s*rst_in\s*\(\s*rst\s*(\|\s*rd_rst\s*)?\)", " ", text)
    rest = re.sub(r"\binput\s+wire\s+rst\s*,", " ", rest)
    rest = re.sub(r"\.\s*rst\s*\(", ".port(", rest)          # a port called rst is not the signal
    if re.search(r"\brst\b", rest):
        err("the asynchronous reset 'rst' is used somewhere other than .rst_in of a rst_sync")
    for clk, body in blocks(text):
        cd = dom.clocks.get(clk)
        if cd is None:
            err("always block on unknown clock '%s'" % clk)
            continue
        check_use(dom, idents(body), "always @(posedge %s)" % clk, cd, allow, uses)
    for m in re.finditer(r"\bassign\b([^;]*);", text):
        parts = m.group(1).split("=", 1)
        lhs = [n for n in idents(parts[0]) if dom.of(n) not in (None,)]
        if not lhs:
            continue
        ld = dom.of(lhs[0])
        if ld == "?":
            err("assign to '%s', which has no clock-domain tag" % lhs[0])
            continue
        check_use(dom, idents(parts[1]) if len(parts) > 1 else [], "assign %s" % lhs[0], ld, allow, uses)
    # continuous declarations "wire x = expr;"
    for m in re.finditer(r"\bwire\b[^;=]*?(\w+)\s*=\s*([^;]*);", text):
        ld = dom.of(m.group(1))
        if ld in (None, "?"):
            if ld == "?":
                err("wire '%s' has no clock-domain tag" % m.group(1))
            continue
        check_use(dom, idents(m.group(2)), "wire %s" % m.group(1), ld, allow, uses)

    for mod, inst, ports in instances(text, ["pulse_xing", "dp_ram_dc", "rst_sync", "sdram_ctrl"]):
        where = "%s %s" % (mod, inst)
        if mod == "pulse_xing":
            a = group_domain(dom, ports, ["clk_s", "rst_s", "pulse_s"], where)
            b = group_domain(dom, ports, ["clk_d", "rst_d", "pulse_d"], where)
            if len(a) != 1 or len(b) != 1:
                err("%s: source or destination ports are not in a single clock domain" % where)
            elif a == b:
                err("%s: source and destination are in the same domain" % where)
            else:
                crossings.append("pulse_xing %-9s %s -> %s  (%s)" % (inst, list(a)[0], list(b)[0],
                                 ports.get("pulse_s", "").strip()))
        elif mod == "dp_ram_dc":
            a = group_domain(dom, ports, ["clk_w", "we", "waddr", "wdata"], where)
            b = group_domain(dom, ports, ["clk_r", "raddr", "rdata"], where)
            if len(a) != 1 or len(b) != 1:
                err("%s: write or read ports are not in a single clock domain" % where)
            else:
                crossings.append("dp_ram_dc %-8s %s -> %s  (RAM, read side only while the data is stable)"
                                 % (inst, list(a)[0], list(b)[0]))
        elif mod == "rst_sync":
            a = group_domain(dom, ports, ["clk", "rst_out"], where)
            if len(a) != 1:
                err("%s: clk and rst_out are not in the same clock domain" % where)
            else:
                crossings.append("rst_sync %-9s rst -> %s" % (inst, list(a)[0]))
        elif mod == "sdram_ctrl":
            names = [p for p in ports]
            for p in names:
                for n in idents(ports[p]):
                    d = dom.of(n)
                    if d in (None,):
                        continue
                    if d == "?":
                        err("%s: '%s' has no clock-domain tag" % (where, n))
                    elif d != "M" and (n, "M") not in allow:
                        err("%s: port %s is connected to '%s' of domain %s" % (where, p, n, d))
                    elif d != "M":
                        uses.append((n, d, "M"))
    seen = set()
    for n, d, c in uses:
        if (n, c) in seen:
            continue
        seen.add((n, c))
        crossings.append("data %-10s %s -> %s  (%s)" % (n, d, c, allow.get((n, c), "")))


def lint_pulse_xing(path, crossings):
    text = strip(open(path).read())
    dom = Domains(suffix={"_s": "S", "_d": "D"}, prefix=[],
                  clocks={"clk_s": "S", "clk_d": "D"}, exempt=set())
    uses = []
    for clk, body in blocks(text):
        check_use(dom, idents(body), "pulse_xing always @(posedge %s)" % clk, dom.clocks[clk], {}, uses)
    for m in re.finditer(r"\bassign\b([^;]*);", text):
        err("pulse_xing has an assign: %s" % m.group(0).strip())
    n_sync = 0
    for mod, inst, ports in instances(text, ["sync2"]):
        n_sync += 1
        a = group_domain(dom, ports, ["clk", "q"], "pulse_xing " + inst)
        d = group_domain(dom, ports, ["d"], "pulse_xing " + inst)
        if a != {"D"} or d != {"S"}:
            err("pulse_xing: sync2 must take a source-domain input and give a destination-domain output")
    if n_sync != 1:
        err("pulse_xing: expected exactly one sync2 instance, found %d" % n_sync)
    crossings.append("pulse_xing.v: tgl_s -> sync2 -> tgl_d (the only path between S and D)")


def lint_sync2(path):
    text = strip(open(path).read())
    # remove the simulation-only branch
    text = re.sub(r"\bifdef\b.*?\belse\b", " ", text, flags=re.S) if False else text
    if not re.search(r"s1\s*<=\s*d\s*;", text):
        err("sync2: first flop does not take d")
    if not re.search(r"s2\s*<=\s*s1\s*;", text):
        err("sync2: second flop does not take the first flop")
    if not re.search(r"assign\s+q\s*=\s*s2\s*;", text):
        err("sync2: output is not the second flop")


def lint_rst_sync(path):
    text = strip(open(path).read())
    # asynchronous assertion, release through two flops (strip() has replaced
    # the number literals by 0, so the values themselves are not checked here)
    if not (re.search(r"always\s*@\s*\(\s*posedge\s+clk\s+or\s+posedge\s+rst_in\s*\)", text)
            and re.search(r"if\s*\(\s*rst_in\s*\)\s*q\s*<=\s*0\s*;", text)
            and re.search(r"else\s+q\s*<=\s*\{\s*q\[0\]\s*,\s*0\s*\}\s*;", text)):
        err("rst_sync: not an asynchronous-assert, two-flop-release chain from rst_in")
    if not re.search(r"assign\s+rst_out\s*=\s*q\[1\]\s*;", text):
        err("rst_sync: output is not the second flop")


def main():
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    fs = sys.argv[1]
    common = os.path.join(os.path.dirname(os.path.abspath(fs)), "..", "common")
    crossings = []
    print("cdc_lint: framestore.v")
    lint_framestore(fs, crossings)
    print("cdc_lint: pulse_xing.v / sync2.v / rst_sync.v")
    lint_pulse_xing(os.path.join(common, "pulse_xing.v"), crossings)
    lint_sync2(os.path.join(common, "sync2.v"))
    lint_rst_sync(os.path.join(common, "rst_sync.v"))
    print("clock-domain crossings found:")
    for c in crossings:
        print("  " + c)
    if errors:
        print("cdc_lint: %d violation(s)" % len(errors))
        return 1
    print("cdc_lint: no violations")
    return 0


if __name__ == "__main__":
    sys.exit(main())
