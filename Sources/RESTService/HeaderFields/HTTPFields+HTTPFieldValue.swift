import HTTPTypes

extension HTTPFields {
    /// The value of the field `type` reads, parsed, or `nil` when these fields don't include it.
    ///
    /// A field on more than one line is parsed once, its lines joined with a comma and a space (RFC
    /// 9110 §5.3), or with a semicolon and a space for `Cookie`. A single-valued field such as
    /// `Content-Type` then throws, as ``HTTPFieldValue`` describes. `Set-Cookie` "cannot be
    /// combined into a single field value" (§5.3), so parse each of `self[values: .setCookie]` on
    /// its own instead.
    ///
    /// A field whose bytes aren't all UTF-8 reaches a type whose grammar carries obs-text (RFC
    /// 9110 §5.5) as ISO-8859-1 text, each byte the character of the same number, as
    /// ``HTTPFieldValue`` describes; other types get each such byte as U+FFFD.
    ///
    /// - Parameters:
    ///   - type: The type of the field's value.
    ///   - context: What parsing the value needs besides its text.
    /// - Returns: The parsed value, or `nil` when the field is absent.
    /// - Throws: The type's ``HTTPFieldValue/Failure`` when the field is present but malformed.
    /// - Complexity: O(*n*) in the number of fields, plus the parse.
    public func value<Value: HTTPFieldValue>(_ type: Value.Type, context: Value.Context) throws(Value.Failure) -> Value? {
        let fields = self[fields: Value.fieldName]
        guard let first = fields.first else { return nil }
        let separator = Value.fieldName == .cookie ? "; " : ", "
        if let isoLatin1Type = Value.self as? any ISOLatin1FieldValue.Type, !fields.allSatisfy(\.isUTF8) {
            return try Value.parse(isoLatin1FieldValue: fields.isoLatin1Value(separator: separator), context: context, as: isoLatin1Type)
        }
        // How `self[name]` joins the lines, without finding them a second time.
        let fieldValue = fields.count == 1 ? first.value : fields.map(\.value).joined(separator: separator)
        return try Value(fieldValue, context: context)
    }

    /// The value of the field `type` reads, parsed, or `nil` when these fields don't include it,
    /// for a type whose parsing needs nothing but the field's text.
    ///
    /// A field on more than one line is parsed once, its lines joined as
    /// ``value(_:context:)`` joins them; read `Set-Cookie` line by line instead.
    ///
    /// - Parameter type: The type of the field's value.
    /// - Returns: The parsed value, or `nil` when the field is absent.
    /// - Throws: The type's ``HTTPFieldValue/Failure`` when the field is present but malformed.
    /// - Complexity: O(*n*) in the number of fields, plus the parse.
    public func value<Value: HTTPFieldValue>(_ type: Value.Type) throws(Value.Failure) -> Value? where Value.Context == Void {
        try value(type, context: ())
    }

    /// Sets the field `value`'s type names to the value, serialized, replacing every line of that
    /// field these fields had.
    ///
    /// Inside a request modifier:
    ///
    /// ```swift
    /// var request = $0
    /// request.headerFields.setValue(MediaType.applicationJSON)
    /// return request
    /// ```
    ///
    /// A value read from a field whose bytes aren't all UTF-8 is sent as those bytes, as
    /// ``HTTPFieldValue`` describes; any other is sent as its ``HTTPFieldValue/fieldValue``'s UTF-8.
    ///
    /// - Parameter value: The field's new value.
    /// - Complexity: O(*n*) in the number of fields, plus the serialization.
    public mutating func setValue<Value: HTTPFieldValue>(_ value: Value) {
        if let isoLatin1Value = value as? any ISOLatin1FieldValue, let bytes = isoLatin1Value.isoLatin1FieldValueBytes {
            self[fields: Value.fieldName] = [HTTPField(name: Value.fieldName, value: bytes)]
        } else {
            self[Value.fieldName] = value.fieldValue
        }
    }
}

extension HTTPFieldValue {
    // `ISOLatin1FieldValue` is internal, so `value(_:context:)` reaches it through a dynamic cast
    // of `Self`, and `type` is `Self`'s own metatype: each force cast below converts a value to
    // the type it already has, which the compiler can't see through the cast, so none can fire.
    /// Parses `fieldValue`, ISO-8859-1 text, as `type`, which is `Self`.
    fileprivate static func parse<ISOLatin1Value: ISOLatin1FieldValue>(
        isoLatin1FieldValue fieldValue: String,
        context: Context,
        as type: ISOLatin1Value.Type
    ) throws(Failure) -> Self {
        do {
            return try ISOLatin1Value(isoLatin1FieldValue: fieldValue, context: context as! ISOLatin1Value.Context) as! Self
        } catch {
            throw error as! Failure
        }
    }
}
