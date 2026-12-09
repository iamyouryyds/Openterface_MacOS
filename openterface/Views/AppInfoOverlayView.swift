/*
* ========================================================================== *
*                                                                            *
*    This file is part of the Openterface Mini KVM                           *
*                                                                            *
*    Copyright (C) 2024   <info@openterface.com>                             *
*                                                                            *
*    This program is free software: you can redistribute it and/or modify    *
*    it under the terms of the GNU General Public License as published by    *
*    the Free Software Foundation version 3.                                 *
*                                                                            *
*    This program is distributed in the hope that it will be useful, but     *
*    WITHOUT ANY WARRANTY; without even the implied warranty of              *
*    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU        *
*    General Public License for more details.                                *
*                                                                            *
*    You should have received a copy of the GNU General Public License       *
*    along with this program. If not, see <http://www.gnu.org/licenses/>.    *
*                                                                            *
* ========================================================================== *
*/

import SwiftUI

struct AppInfoOverlayView: View {
    @State private var updateTrigger = UUID()
    
    let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()
    
    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            HStack(alignment: .top, spacing: 16) {
                // Column 1: Video & Control
                VStack(alignment: .leading, spacing: 8) {
                    // Video Chipset
                    sectionView(title: String(localized: "Video Chipset"), content: [
                        (String(localized: "Type"), formatVideoChipsetType(AppStatus.videoChipsetType)),
                        (String(localized: "Firmware"), AppStatus.videoFirmwareVersion.isEmpty ? "N/A" : AppStatus.videoFirmwareVersion),
                        (String(localized: "HDMI Signal"), AppStatus.hasHdmiSignal ?? false ? String(localized: "Yes") : String(localized: "No"))
                    ])
                    
                    Divider()
                        .background(Color.white.opacity(0.3))
                    
                    // Control Chipset
                    sectionView(title: String(localized: "Control Chipset"), content: [
                        (String(localized: "Type"), formatControlChipsetType(AppStatus.controlChipsetType)),
                        (String(localized: "Status"), AppStatus.isControlChipsetReady ? String(localized: "Ready") : String(localized: "Not Ready")),
                        (String(localized: "Version"), String(AppStatus.chipVersion)),
                    ])
                }
                .frame(minWidth: 200, alignment: .topLeading)
                
                Divider()
                    .frame(maxHeight: .infinity)
                    .background(Color.white.opacity(0.3))
                
                // Column 2: Display & Resolution
                VStack(alignment: .leading, spacing: 8) {
                    // Video Resolution
                    sectionView(title: String(localized: "Resolution"), content: [
                        (String(localized: "Size"), "\(AppStatus.hidReadResolusion.width) x \(AppStatus.hidReadResolusion.height)"),
                        ("FPS", String(format: "%.1f", AppStatus.hidReadFps)),
                        (String(localized: "Pixel Clock"), "\(AppStatus.hidReadPixelClock) MHz"),
                        (String(localized: "Display"), AppStatus.videoDimensions.width > 0 && AppStatus.videoDimensions.height > 0
                            ? "\(Int(AppStatus.videoDimensions.width)) x \(Int(AppStatus.videoDimensions.height))"
                            : "N/A")
                    ])
                    
                    Divider()
                        .background(Color.white.opacity(0.3))
                    
                    // Video Timing
                    sectionView(title: String(localized: "Timing"), content: [
                        ("H Total", "\(AppStatus.hidInputHTotal) (HST: \(AppStatus.hidInputHst))"),
                        ("V Total", "\(AppStatus.hidInputVTotal) (VST: \(AppStatus.hidInputVst))"),
                        ("Hsync", String(AppStatus.hidInputHsyncWidth)),
                        ("Vsync", String(AppStatus.hidInputVsyncWidth))
                    ])
                    
                    Divider()
                        .background(Color.white.opacity(0.3))
                    
                    // Video Rect
                    sectionView(title: String(localized: "Active Video Rect"), content: [
                        ("X", String(format: "%.0f", AppStatus.activeVideoRect.origin.x)),
                        ("Y", String(format: "%.0f", AppStatus.activeVideoRect.origin.y)),
                        ("W", String(format: "%.0f", AppStatus.activeVideoRect.width)),
                        ("H", String(format: "%.0f", AppStatus.activeVideoRect.height)),
                        (String(localized: "Ratio"), getActiveAspectRatio())
                    ])
                }
                .frame(minWidth: 200, alignment: .topLeading)
                
                Divider()
                    .frame(maxHeight: .infinity)
                    .background(Color.white.opacity(0.3))
                
                // Column 3: Connection & Switch
                VStack(alignment: .leading, spacing: 8) {
                    // Connection Status
                    sectionView(title: String(localized: "Connection"), content: [
                        (String(localized: "Target"), AppStatus.isTargetConnected ? "✓" : "✗"),
                        (String(localized: "Keyboard"), AppStatus.isKeyboardConnected ?? false ? "✓" : "✗"),
                        (String(localized: "Mouse"), AppStatus.isMouseConnected ?? false ? "✓" : "✗"),
                        ("HDMI", AppStatus.isHDMIConnected ? "✓" : "✗")
                    ])
                    
                    Divider()
                        .background(Color.white.opacity(0.3))
                    
                    // Switch Status
                    sectionView(title: String(localized: "Switch"), content: [
                        (String(localized: "Hardware"), AppStatus.isHardwareSwitchOn ? "Target" : "Host"),
                        (String(localized: "Software"), AppStatus.isSoftwareSwitchOn ? "Target" : "Host"),
                        ("USB", AppStatus.isUSBSwitchConnectToTarget ? String(localized: "Target") : String(localized: "Host"))
                    ])
                    
                    Divider()
                        .background(Color.white.opacity(0.3))
                    
                    // Window & View
                    sectionView(title: String(localized: "Window"), content: [
                        ("X", String(format: "%.0f", AppStatus.currentWindow.origin.x)),
                        ("Y", String(format: "%.0f", AppStatus.currentWindow.origin.y)),
                        ("W", String(format: "%.0f", AppStatus.currentWindow.width)),
                        ("H", String(format: "%.0f", AppStatus.currentWindow.height))
                    ])
                    
                    Divider()
                        .background(Color.white.opacity(0.3))
                    
                    // View Rect
                    sectionView(title: String(localized: "View"), content: [
                        ("X", String(format: "%.0f", AppStatus.currentView.origin.x)),
                        ("Y", String(format: "%.0f", AppStatus.currentView.origin.y)),
                        ("W", String(format: "%.0f", AppStatus.currentView.width)),
                        ("H", String(format: "%.0f", AppStatus.currentView.height)),
                        (String(localized: "Ratio"), getMatchedAspectRatio())
                    ])
                }
                .frame(minWidth: 200, alignment: .topLeading)
                
                Divider()
                    .frame(maxHeight: .infinity)
                    .background(Color.white.opacity(0.3))
                
                // Column 4: Lock States & Misc
                VStack(alignment: .leading, spacing: 8) {
                    // Lock States
                    sectionView(title: String(localized: "Locks"), content: [
                        ("Num", AppStatus.isNumLockOn ? String(localized: "On") : String(localized: "Off")),
                        ("Caps", AppStatus.isCapLockOn ? String(localized: "On") : String(localized: "Off")),
                        (String(localized: "H Caps"), AppStatus.isHostCapLockOn ? String(localized: "On") : String(localized: "Off")),
                        ("Scroll", AppStatus.isScrollOn ? String(localized: "On") : String(localized: "Off"))
                    ])
                    
                    Divider()
                        .background(Color.white.opacity(0.3))
                    
                    // Misc
                    sectionView(title: String(localized: "Misc"), content: [
                        (String(localized: "Audio"), AppStatus.isAudioEnabled ? String(localized: "On") : String(localized: "Off")),
                        (String(localized: "Serial"), AppStatus.serialPortName),
                        (String(localized: "Baud"), String(AppStatus.serialPortBaudRate)),
                        (String(localized: "Log Mode"), AppStatus.isLogMode ? String(localized: "On") : String(localized: "Off"))
                    ])
                    
                    Divider()
                        .background(Color.white.opacity(0.3))
                    
                    // UI States
                    sectionView(title: "UI", content: [
                        (String(localized: "Mouse In"), AppStatus.isMouseInView ? String(localized: "Yes") : String(localized: "No")),
                        (String(localized: "Focus"), AppStatus.isFouceWindow ? String(localized: "Yes") : String(localized: "No")),
                        (String(localized: "Edge"), AppStatus.isMouseEdge ? String(localized: "Yes") : String(localized: "No")),
                        (String(localized: "Cursor"), AppStatus.isCursorHidden ? String(localized: "Hidden") : String(localized: "Visible")),
                        ("OCR", AppStatus.isAreaOCRing ? "Running" : String(localized: "Idle"))
                    ])
                }
                .frame(minWidth: 200, alignment: .topLeading)
            }
            .fixedSize(horizontal: false, vertical: false)
            .padding(8)
            .background(Color.black.opacity(0.75))
            .foregroundColor(.white)
            .cornerRadius(8)
            .allowsHitTesting(false)
            .id(updateTrigger)
        }
        .onReceive(timer) { _ in
            updateTrigger = UUID()
        }
    }
    
    private func sectionView(title: String, content: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(.caption, design: .monospaced))
                .fontWeight(.bold)
                .foregroundColor(.yellow)
            
            ForEach(content, id: \.0) { label, value in
                HStack(spacing: 4) {
                    Text(label + ":")
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: 80, alignment: .leading)
                    Text(value)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1)
                }
            }
        }
    }
    
    private func formatVideoChipsetType(_ type: VideoChipsetType) -> String {
        switch type {
        case .ms2109:
            return "MS2109"
        case .ms2109s:
            return "MS2109S"
        case .ms2130s:
            return "MS2130S"
        case .unknown:
            return "Unknown"
        }
    }
    
    private func getMatchedAspectRatio() -> String {
        let view = AppStatus.currentView
        
        // Guard against zero dimensions
        guard view.width > 0 && view.height > 0 else {
            return "N/A"
        }
        
        let aspectRatio = view.width / view.height
        let tolerance: CGFloat = 0.01
        
        // Find the closest matching aspect ratio from AspectRatioOption
        var closestMatch: AspectRatioOption? = nil
        var closestDifference: CGFloat = CGFloat.infinity
        
        for option in AspectRatioOption.allCases {
            let difference = abs(aspectRatio - option.widthToHeightRatio)
            if difference < closestDifference {
                closestDifference = difference
                closestMatch = option
                
                // If within tolerance, use exact match
                if difference < tolerance {
                    break
                }
            }
        }
        
        let ratioString = String(format: "%.3f", aspectRatio)
        if let match = closestMatch {
            return "\(match.rawValue) (\(ratioString))"
        }
        
        return ratioString
    }
    
    private func getActiveAspectRatio() -> String {
        let rect = AppStatus.activeVideoRect
        
        // Guard against zero dimensions
        guard rect.width > 0 && rect.height > 0 else {
            return "N/A"
        }
        
        let aspectRatio = rect.width / rect.height
        let tolerance: CGFloat = 0.01
        
        // Find the closest matching aspect ratio from AspectRatioOption
        var closestMatch: AspectRatioOption? = nil
        var closestDifference: CGFloat = CGFloat.infinity
        
        for option in AspectRatioOption.allCases {
            let difference = abs(aspectRatio - option.widthToHeightRatio)
            if difference < closestDifference {
                closestDifference = difference
                closestMatch = option
                
                // If within tolerance, use exact match
                if difference < tolerance {
                    break
                }
            }
        }
        
        let ratioString = String(format: "%.3f", aspectRatio)
        if let match = closestMatch {
            return "\(match.rawValue) (\(ratioString))"
        }
        
        return ratioString
    }
    
    private func formatControlChipsetType(_ type: ControlChipsetType) -> String {
        switch type {
        case .ch9329:
            return "CH9329"
        case .ch32v208:
            return "CH32V208"
        case .unknown:
            return "Unknown"
        }
    }
    
    private func formatSDCardDirection(_ direction: SDCardDirection) -> String {
        switch direction {
        case .host:
            return "Host"
        case .target:
            return "Target"
        case .unknown:
            return "Unknown"
        }
    }
}
