#if os(Android) || os(Linux)
import Foundation

extension UnitLength {
    // Foundation on the pinned Android toolchain rounds a mile to 1609.34 m.
    // Keep Apple's millimetre precision when converting to another length.
    @_silgen_name("__wrap_$s10Foundation10UnitLengthC5milesACvgZ")
    static func androidMiles() -> UnitLength {
        UnitLength(symbol: "mi", converter: UnitConverterLinear(coefficient: 1_609.344))
    }
}
#endif
