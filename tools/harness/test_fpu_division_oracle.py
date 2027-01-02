#!/usr/bin/env python3
"""Validate literal FDIV.S, FSQRT.S and fused controls using rational neighboring encodings.

This checker is independent of the VHDL restoring quotient and normalization.
It treats the binary32 bit patterns as an ordered set of exact rationals
and finds the neighboring representable magnitudes by binary search.
"""
from fractions import Fraction
from pathlib import Path
import re
import unittest

MAX_FINITE = 0x7F7FFFFF
INFINITY = 0x7F800000
QUIET_NAN = 0x7FC00000
NV, DZ, OF, UF, NX = 16, 8, 4, 2, 1
MODES = ("RNE", "RTZ", "RDN", "RUP", "RMM")


def finite(word: int) -> Fraction:
    exponent, fraction = word >> 23, word & 0x7FFFFF
    if exponent == 0:
        return Fraction(fraction, 1 << 149)
    significand = (1 << 23) | fraction
    power = exponent - 150
    return Fraction(significand << power) if power >= 0 else Fraction(significand, 1 << -power)


def division(lhs: int, rhs: int, mode: str) -> tuple[int, int]:
    if mode not in MODES:
        raise ValueError("Unsupported rounding mode")
    sign = (lhs ^ rhs) & 0x80000000
    a, b = lhs & 0x7FFFFFFF, rhs & 0x7FFFFFFF
    if a > INFINITY or b > INFINITY:
        signaling = any(w > INFINITY and not (w & 0x400000) for w in (a, b))
        return QUIET_NAN, NV if signaling else 0
    if (a == b == 0) or (a == b == INFINITY):
        return QUIET_NAN, NV
    if a == INFINITY:
        return sign | INFINITY, 0
    if b == 0:
        return sign | INFINITY, DZ
    if a == 0 or b == INFINITY:
        return sign, 0

    exact = finite(a) / finite(b)
    lo, hi = 0, MAX_FINITE
    while lo < hi:
        mid = (lo + hi + 1) // 2
        if finite(mid) <= exact:
            lo = mid
        else:
            hi = mid - 1
    lower = finite(lo)
    if lower == exact:
        return sign | lo, 0
    upper = finite(lo + 1) if lo < MAX_FINITE else Fraction(1 << 128)
    outward = (mode == "RUP" and sign == 0) or (mode == "RDN" and sign != 0)
    increment = outward
    if mode == "RNE":
        increment = exact - lower > upper - exact or (
            exact - lower == upper - exact and lo % 2 == 1
        )
    elif mode == "RMM":
        increment = exact - lower >= upper - exact

    # Overflow is assessed against rounding with an unbounded exponent.
    # Merely being above max finite does not overflow in an inward mode
    # until the unbounded rounded result reaches 2^128.
    if lo == MAX_FINITE and (exact >= upper or increment):
        magnitude = INFINITY if mode in ("RNE", "RMM") or outward else MAX_FINITE
        return sign | magnitude, OF | NX
    rounded = lo + int(increment)
    return sign | rounded, NX | (UF if rounded < 0x00800000 else 0)



def square_root(word: int, mode: str) -> tuple[int, int]:
    if mode not in MODES:
        raise ValueError("Unsupported rounding mode")
    magnitude = word & 0x7FFFFFFF
    if magnitude > INFINITY:
        return QUIET_NAN, 0 if magnitude & 0x400000 else NV
    if magnitude == 0:
        return word, 0
    if word >> 31:
        return QUIET_NAN, NV
    if magnitude == INFINITY:
        return word, 0
    exact = finite(magnitude)
    lo, hi = 0, MAX_FINITE
    while lo < hi:
        mid = (lo + hi + 1) // 2
        if finite(mid) ** 2 <= exact:
            lo = mid
        else:
            hi = mid - 1
    lower = finite(lo)
    if lower ** 2 == exact:
        return lo, 0
    upper = finite(lo + 1)
    midpoint_squared = ((lower + upper) / 2) ** 2
    increment = mode == "RUP" or (
        mode in ("RNE", "RMM") and
        (exact > midpoint_squared or (exact == midpoint_squared and (mode == "RMM" or lo % 2)))
    )
    return lo + int(increment), NX



def fused(lhs: int, rhs: int, addend: int, operation: str, mode: str) -> tuple[int, int]:
    a, b, c = (w & 0x7FFFFFFF for w in (lhs, rhs, addend))
    pn = ((lhs ^ rhs) >> 31) ^ int(operation in ("FNMSUB", "FNMADD"))
    cn = (addend >> 31) ^ int(operation in ("FMSUB", "FNMADD"))
    if (a == 0 and b == INFINITY) or (a == INFINITY and b == 0):
        return QUIET_NAN, NV
    if any(w > INFINITY and not (w & 0x400000) for w in (a, b, c)):
        return QUIET_NAN, NV
    if any(w > INFINITY for w in (a, b, c)):
        return QUIET_NAN, 0
    if a == INFINITY or b == INFINITY:
        if c == INFINITY and pn != cn:
            return QUIET_NAN, NV
        return INFINITY | (pn << 31), 0
    if c == INFINITY:
        return INFINITY | (cn << 31), 0
    exact = (-1 if pn else 1)*finite(a)*finite(b) + (-1 if cn else 1)*finite(c)
    if exact == 0:
        negative = pn if pn == cn else int(mode == "RDN")
        return negative << 31, 0
    sign = 0x80000000 if exact < 0 else 0
    exact = abs(exact)
    lo, hi = 0, MAX_FINITE
    while lo < hi:
        mid = (lo + hi + 1)//2
        if finite(mid) <= exact:
            lo = mid
        else:
            hi = mid - 1
    lower = finite(lo)
    if lower == exact:
        return sign | lo, 0
    upper = finite(lo+1) if lo < MAX_FINITE else Fraction(1 << 128)
    outward = (mode == "RUP" and sign == 0) or (mode == "RDN" and sign != 0)
    increment = outward
    if mode == "RNE":
        increment = exact - lower > upper - exact or (
            exact - lower == upper - exact and lo % 2 == 1
        )
    elif mode == "RMM":
        increment = exact - lower >= upper - exact
    if lo == MAX_FINITE and (exact >= upper or increment):
        return sign | (INFINITY if mode in ("RNE", "RMM") or outward else MAX_FINITE), OF | NX
    rounded = lo + int(increment)
    return sign | rounded, NX | (UF if rounded < 0x00800000 else 0)


class DivisionOracleTest(unittest.TestCase):
    def test_special_values_and_boundaries(self):
        self.assertEqual(division(0x3F800000, 0, "RNE"), (INFINITY, DZ))
        self.assertEqual(division(INFINITY, 0, "RNE"), (INFINITY, 0))
        self.assertEqual(division(0, 0, "RNE"), (QUIET_NAN, NV))
        self.assertEqual(division(0x7F800001, 0x3F800000, "RNE"), (QUIET_NAN, NV))
        self.assertEqual(division(0x3F800000, 0x40400000, "RDN"), (0x3EAAAAAA, NX))
        self.assertEqual(division(0x00800000, 0x40000000, "RNE"), (0x00400000, 0))
        self.assertEqual(division(1, 0x40000000, "RNE"), (0, UF | NX))
        self.assertEqual(division(1, 0x40000000, "RMM"), (1, UF | NX))
        self.assertEqual(division(0x80000001, 0x40000000, "RDN"), (0x80000001, UF | NX))
        self.assertEqual(division(MAX_FINITE, 0x3F000000, "RTZ"), (MAX_FINITE, OF | NX))

    def test_committed_native_controls(self):
        source = (Path(__file__).resolve().parents[2] / "sim" / "tb_talos_fpu.vhd").read_text()
        pattern = re.compile(
            r'check_signed_cvt\(x"([0-9A-F]{8})", RM_(RNE|RTZ|RDN|RUP|RMM), '
            r'x"([0-9A-F]{8})", "([01]{5})", x"([0-9A-F]{8})", FPU_DIV\);'
        )
        controls = pattern.findall(source)
        self.assertEqual(len(controls), 410)
        coverage = {}
        for a, mode, expected, flags, b in controls:
            left, right = int(a, 16), int(b, 16)
            key = left, right
            modes = coverage.setdefault(key, set())
            self.assertNotIn(mode, modes)
            modes.add(mode)
            with self.subTest(a=a, b=b, mode=mode):
                self.assertEqual(division(left, right, mode), (int(expected, 16), int(flags, 2)))
        self.assertEqual(len(coverage), 82)
        self.assertTrue(all(modes == set(MODES) for modes in coverage.values()))


    def test_sqrt_literal_controls(self):
        source = (Path(__file__).resolve().parents[2] / "sim" / "tb_talos_fpu.vhd").read_text()
        pattern = re.compile(
            r'check_signed_cvt\(x"([0-9A-F]{8})", RM_(RNE|RTZ|RDN|RUP|RMM), '
            r'x"([0-9A-F]{8})", "([01]{5})", x"7FC01234", FPU_SQRT\);'
        )
        controls = pattern.findall(source)
        self.assertEqual(len(controls), 270)
        coverage = {}
        for a, mode, expected, flags in controls:
            modes = coverage.setdefault(a, set())
            self.assertNotIn(mode, modes)
            modes.add(mode)
            with self.subTest(a=a, mode=mode):
                self.assertEqual(square_root(int(a, 16), mode), (int(expected, 16), int(flags, 2)))
        self.assertEqual(len(coverage), 54)
        self.assertTrue(all(modes == set(MODES) for modes in coverage.values()))


    def test_fused_literal_controls(self):
        source = (Path(__file__).resolve().parents[2] / "sim" / "tb_talos_fpu.vhd").read_text()
        pattern = re.compile(
            r'check_signed_cvt\(x"([0-9A-F]{8})", RM_(RNE|RTZ|RDN|RUP|RMM), '
            r'x"([0-9A-F]{8})", "([01]{5})", x"([0-9A-F]{8})", '
            r'FPU_(FMADD|FMSUB|FNMSUB|FNMADD), x"([0-9A-F]{8})"\);'
        )
        controls = pattern.findall(source)
        self.assertEqual(len(controls), 640)
        coverage = {}
        for a, mode, expected, flags, b, operation, c in controls:
            key = a,b,c,operation
            seen = coverage.setdefault(key,set())
            self.assertNotIn(mode,seen)
            seen.add(mode)
            with self.subTest(a=a,b=b,c=c,op=operation,mode=mode):
                self.assertEqual(fused(int(a,16),int(b,16),int(c,16),operation,mode),
                                 (int(expected,16),int(flags,2)))
        self.assertEqual(len(coverage),128)
        self.assertTrue(all(seen == set(MODES) for seen in coverage.values()))


if __name__ == "__main__":
    unittest.main()
