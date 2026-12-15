import Foundation

/// A file to send: a picture for a post, a profile picture.
public struct FileUpload: Sendable, Hashable {
	public var data: Data
	/// "picture.jpg". The server keeps its extension.
	public var filename: String
	/// "image/jpeg".
	public var mimeType: String

	public init(data: Data, filename: String, mimeType: String) {
		self.data = data
		self.filename = filename
		self.mimeType = mimeType
	}
}

/// A `multipart/form-data` body: text fields, then files.
struct MultipartForm {
	var fields: [(String, String)]
	var files: [(name: String, file: FileUpload)]
	let boundary: String

	init(fields: [(String, String)] = [], files: [(name: String, file: FileUpload)] = [], boundary: String = "Boundary-\(UUID().uuidString)") {
		self.fields = fields
		self.files = files
		self.boundary = boundary
	}

	var contentType: String { "multipart/form-data; boundary=\(boundary)" }

	var body: Data {
		var body = Data()
		func line(_ text: String) {
			body.append(Data("\(text)\r\n".utf8))
		}
		for (name, value) in fields {
			line("--\(boundary)")
			line("Content-Disposition: form-data; name=\"\(Self.quoted(name))\"")
			line("")
			line(value)
		}
		for (name, file) in files {
			line("--\(boundary)")
			line("Content-Disposition: form-data; name=\"\(Self.quoted(name))\"; filename=\"\(Self.quoted(file.filename))\"")
			line("Content-Type: \(file.mimeType)")
			line("")
			body.append(file.data)
			line("")
		}
		line("--\(boundary)--")
		return body
	}

	/// A name or file name inside the header's quotes: a quote or a line
	/// break would end it early.
	static func quoted(_ text: String) -> String {
		String(text.map { "\"\r\n".contains($0) ? "_" : $0 })
	}
}
