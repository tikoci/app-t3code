// Create the empty EFI variable store an Apple-backend UTM bundle needs.
//   swift efi-vars.swift <path>
import Foundation
import Virtualization

_ = try VZEFIVariableStore(creatingVariableStoreAt: URL(fileURLWithPath: CommandLine.arguments[1]))
