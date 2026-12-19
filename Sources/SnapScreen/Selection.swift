import CoreGraphics

/// What the user picked in the overlay. All rects are in CoreGraphics global coordinates.
enum Selection {
    case window(DetectedWindow)
    case region(CGRect)
    case display(CGDirectDisplayID)
}
