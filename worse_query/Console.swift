//
//  Console.swift
//  worse_query
//
//  Created by Taj C on 9/2/26.
//

import Foundation
import Combine

// I ended up completely redoing the logging setup this time around.
class Console: ObservableObject {
    @Published var output = ""
    
    private var pipe: Pipe?
    private var originalOut: Int32 = 0
    private var started = false

    deinit {
        // Detach the handler before the pipe is released or the readability
        // handler can fire on a freed file handle and crash (EXC_BAD_ACCESS).
        pipe?.fileHandleForReading.readabilityHandler = nil
        pipe = nil
        if originalOut > 0 {
            dup2(originalOut, STDOUT_FILENO)
            close(originalOut)
        }
    }

    func start() {
        // onAppear fires on every return to the root view; starting again would
        // replace the pipe while its readability handler is still live, which is
        // a use-after-free (crash on exiting back to the main menu). Start once.
        guard !started else { return }
        started = true

        // Make a new pipe
        let newPipe = Pipe()
        pipe = newPipe
        // Save original stdout fd
        originalOut = dup(STDOUT_FILENO)
        
        // Redirect to our pipe
        dup2(newPipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        setvbuf(stdout, nil, _IONBF, 0)
        
        // Read from our pipe
        newPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            
            // Write to stdout
            if let self = self {
                data.withUnsafeBytes { rawBuffer in
                    if let base = rawBuffer.baseAddress, data.count > 0 {
                        _ = write(self.originalOut, base, data.count)
                    }
                }
            }
            
            // Write stdout to our output var
            if let string = String(data: data, encoding: .utf8), !string.isEmpty {
                DispatchQueue.main.async {
                    self?.output += string
                }
            }
        }
        
        print("hello world (again)")
    }
}
