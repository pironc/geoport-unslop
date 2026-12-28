// Run with ./test.sh
func check(_ text: String, _ latitude: Double?, _ longitude: Double?, line: Int = #line) {
    let result = parseCoordinate(text)
    precondition(result?.latitude == latitude && result?.longitude == longitude, "line \(line): \(text) gave \(String(describing: result))")
}

check("43.238, 76.945", 43.238, 76.945)
check("43.238 76.945", 43.238, 76.945)
check(" -33.86;151.21 ", -33.86, 151.21)
check("90, -180", 90, -180)
check("91, 0", nil, nil)
check("0, 181", nil, nil)
check("nan, 0", nil, nil)
check("inf 0", nil, nil)
check("10 Downing Street", nil, nil)
check("48.85", nil, nil)
check("1, 2, 3", nil, nil)
check("", nil, nil)
print("ok")
