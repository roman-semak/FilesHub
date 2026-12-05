import CCurl
import Testing
@testable import Providers

struct FTPFailureTests {
    @Test(arguments: [CURLE_PARTIAL_FILE, CURLE_RECV_ERROR, CURLE_SEND_ERROR, CURLE_FTP_WEIRD_PASV_REPLY])
    func droppedOrDesyncedConnectionIsReportedAsLost(_ code: CURLcode) {
        #expect(FTPFailure(code, reply: 0, message: "").remoteError == .connectionLost)
    }

    @Test(arguments: [CURLE_QUOTE_ERROR, CURLE_REMOTE_FILE_NOT_FOUND, CURLE_FTP_COULDNT_RETR_FILE])
    func refusedCommandKeepsTheConnection(_ code: CURLcode) {
        #expect(FTPFailure.leavesConnectionInSync(code))
    }

    /// A stopped or broken transfer may leave a reply unread: the next request must reconnect.
    @Test(arguments: [CURLE_ABORTED_BY_CALLBACK, CURLE_WRITE_ERROR, CURLE_PARTIAL_FILE, CURLE_FTP_WEIRD_PASV_REPLY])
    func interruptedTransferDropsTheConnection(_ code: CURLcode) {
        #expect(!FTPFailure.leavesConnectionInSync(code))
    }
}
