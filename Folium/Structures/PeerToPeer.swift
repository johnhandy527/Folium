//
//  PeerToPeer.swift
//  Folium
//
//  Created by Jarrod Norwell on 5/7/2026.
//

import Foundation

import Mandarine

nonisolated struct P2P : Codable {
    nonisolated struct Cherry : Codable {
        nonisolated struct Button : Codable {
            let data: Data
            let pressed: Bool
        }
    }
    
    nonisolated struct Cytrus : Codable {
        /// `CytrusButton` lives in the core framework and is not `Codable`, so it
        /// travels as its raw value and is rebuilt on the other side.
        nonisolated struct Button : Codable {
            let button: Int32
            let pressed: Bool
        }
        
        nonisolated struct Thumbstick : Codable {
            let id: Int32
            let x: Float
            let y: Float
        }
        
        /// Touch coordinates are normalised (0...1) so the guest can tap its own
        /// copy of the bottom screen and still land on the right spot on the host.
        nonisolated struct Touch : Codable {
            nonisolated enum Phase : String, Codable {
                case began, moved, ended
            }
            
            let phase: Phase
            let x: Float
            let y: Float
        }
        
        /// Both 3DS screens in one packet, as JPEG, so a guest always shows a
        /// matching pair.
        nonisolated struct Frame : Codable {
            let top: Data
            let bottom: Data
        }
    }
    
    nonisolated struct Mandarine : Codable {
        nonisolated struct Button : Codable {
            let data: Data
            let pressed: Bool
        }
    }
    
    nonisolated struct Plum : Codable {
        nonisolated struct Button : Codable {
            let data: Data
            let pressed: Bool
        }
    }
    
    nonisolated enum DataType : Codable {
        case button(System)
        case frame(System)
        case prepare(System)
        case thumbstick(System)
        case touch(System)
    }
    
    nonisolated struct Frame : Codable {
        let data: Data
    }

    nonisolated struct Packet : Codable {
        var data: Data
        let dataType: DataType
    }
}
