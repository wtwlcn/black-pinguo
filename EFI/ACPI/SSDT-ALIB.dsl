/*
 * SSDT-ALIB.dsl — HONOR BRI-XX (Ryzen 7 8845HS)
 *
 * B-01 (nullarc, Firebat U6C 7840HS): when a USB-C device is plugged in the
 * EC raises an ACPI power-delivery event that calls \_SB.ALIB(0x0C, pkg).
 * Under Darwin / ACPICA that call can fail with AE_AML_NO_RETURN_VALUE
 * (5 in a row), stalling the system ~20-30 s.
 *
 * Evidence on THIS machine:
 *   - DSDT has 9 calls to \_SB.ALIB(0x0C, ...) (DSDT_HONOR_EDK2_____00000002.aml)
 *   - acpi/SSDT_HONOR_EDK2_____00000002.aml is 33814 B, identical in length to
 *     the Firebat reference table, and its ALIB method body (offsets
 *     1487..2978) is BYTE-IDENTICAL to Firebat's. So the same firmware bug
 *     is expected here.
 *
 * Fix, two halves that must stay together:
 *   1. OpenCore ACPI -> Patch (TableSignature SSDT):
 *        Find    14 42 5D 41 4C 49 42 02   (Method(ALIB,2))
 *        Replace 14 42 5D 58 4C 49 42 02   (Method(XLIB,2))
 *      The OEM method stays present (as XLIB) for Windows; the rename frees
 *      the name \_SB.ALIB for this SSDT.
 *      (It matches 1 time in our SSDT_HONOR_EDK2_____00000002.aml. The earlier
 *      "0 matches" note was a DSDT-only scan and is wrong - this patch has
 *      TableSignature SSDT.)
 *   2. this SSDT: under _OSI("Darwin") return Zero for Arg0 == 0x0C, else
 *      forward to the OEM method XLIB(Arg0, Arg1).
 *
 * The .aml is byte-identical to nullarc's hardware/acpi/SSDT-ALIB.aml
 * (94 bytes, 0x0C-only intercept, checksum valid). Do NOT use the older
 * reference/repo-acpi/SSDT-ALIB.aml (98 B): that one also intercepts
 * Arg0 == 1 and forwards it as Zero, which drops a real query.
 *
 * Build:  iasl -ve SSDT-ALIB.dsl
 * Place:  EFI/OC/ACPI/SSDT-ALIB.aml + ACPI/Add, plus the ALIB->XLIB patch
 *         in ACPI/Patch (both enabled, or the SSDT defines a duplicate name).
 */
DefinitionBlock ("", "SSDT", 2, "DRIP", "ALIBFIX", 0x00000000)
{
    External (_SB_.XLIB, MethodObj)

    Scope (_SB)
    {
        Method (ALIB, 2, Serialized)
        {
            // Arg0 == 0x0C : APU power-limit packet from the EC (USB-C PD)
            If (_OSI ("Darwin"))
            {
                If (Arg0 == 0x0C)
                {
                    Return (Zero)
                }
            }

            Return (XLIB (Arg0, Arg1))
        }
    }
}
