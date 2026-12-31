/*
 * SSDT-ALS0.dsl — HONOR BRI-XX  (OPTIONAL, disabled by default)
 *
 * This machine's DSDT has no ambient light sensor object (verified: no ALS0).
 * A dummy ALS makes macOS expose the "Automatically adjust brightness"
 * checkbox and can stabilise the brightness slider on panels driven through
 * \_SB.PCI0.GP17.VGA.LCD._BCL / _BCM (both present on this machine; note there
 * is NO _BQC, so macOS cannot query the current level back).
 *
 * It reports a fixed ambient value, so it does NOT provide real auto-dimming.
 * Enable only if the brightness slider misbehaves without it.
 *
 * Build:  iasl -ve SSDT-ALS0.dsl
 */
DefinitionBlock ("", "SSDT", 2, "HONOR", "ALS0", 0x00001000)
{
    Scope (\_SB)
    {
        Device (ALS0)
        {
            Name (_HID, "ACPI0008")
            Name (_CID, "smc-als")
            Name (_ALI, 0x012C)          // 300 lux, fixed
            Name (_ALR, Package (0x01)
            {
                Package (0x02) { 0x64, 0x012C }
            })
        }
    }
}
