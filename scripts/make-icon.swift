import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Original code-drawn icon; no player portraits or licensed sports photography.
let size = 1024
let bitmap = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let context = NSGraphicsContext(cgContext: bitmap, flipped: false)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
let dark = NSColor(red: 0.035, green: 0.085, blue: 0.075, alpha: 1)
dark.setFill()
NSBezierPath(rect: NSRect(x: 0, y: 0, width: size, height: size)).fill()
NSColor(red: 0.16, green: 0.27, blue: 0.22, alpha: 1).setStroke()
let court = NSBezierPath(rect: NSRect(x: 100, y: 100, width: 824, height: 824))
court.lineWidth = 8
court.stroke()
let center = NSBezierPath()
center.move(to: NSPoint(x: 100, y: 512)); center.line(to: NSPoint(x: 924, y: 512))
center.move(to: NSPoint(x: 512, y: 100)); center.line(to: NSPoint(x: 512, y: 924))
center.lineWidth = 8; center.stroke()
let accent = NSColor(red: 0.80, green: 0.96, blue: 0.32, alpha: 1)
accent.setFill()
NSBezierPath(ovalIn: NSRect(x: 330, y: 330, width: 364, height: 364)).fill()
dark.setStroke()
let seam = NSBezierPath()
seam.move(to: NSPoint(x: 362, y: 410))
seam.curve(to: NSPoint(x: 410, y: 662), controlPoint1: NSPoint(x: 535, y: 450), controlPoint2: NSPoint(x: 530, y: 610))
seam.move(to: NSPoint(x: 615, y: 362))
seam.curve(to: NSPoint(x: 662, y: 615), controlPoint1: NSPoint(x: 490, y: 430), controlPoint2: NSPoint(x: 485, y: 575))
seam.lineWidth = 17; seam.stroke()
accent.setStroke()
let arc = NSBezierPath()
arc.move(to: NSPoint(x: 205, y: 270))
arc.curve(to: NSPoint(x: 790, y: 790), controlPoint1: NSPoint(x: 190, y: 750), controlPoint2: NSPoint(x: 480, y: 860))
arc.lineWidth = 24; arc.lineCapStyle = .round; arc.stroke()
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 710, y: 790)); arrow.line(to: NSPoint(x: 790, y: 790)); arrow.line(to: NSPoint(x: 790, y: 870))
arrow.lineWidth = 24; arrow.lineJoinStyle = .round; arrow.stroke()
NSGraphicsContext.restoreGraphicsState()
let path = "Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, bitmap.makeImage()!, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Unable to write icon") }
