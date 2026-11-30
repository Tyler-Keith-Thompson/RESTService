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
    /// - Parameters:
    ///   - type: The type of the field's value.
    ///   - context: What parsing the value needs besides its text.
    /// - Returns: The parsed value, or `nil` when the field is absent.
    /// - Throws: The type's ``HTTPFieldValue/Failure`` when the field is present but malformed.
    /// - Complexity: O(*n*) in the number of fields, plus the parse.
    public func value<Value: HTTPFieldValue>(_ type: Value.Type, context: Value.Context) throws(Value.Failure) -> Value? {
        guard let fieldValue = self[Value.fieldName] else { return nil }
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
    /// - Parameter value: The field's new value.
    /// - Complexity: O(*n*) in the number of fields, plus the serialization.
    public mutating func setValue<Value: HTTPFieldValue>(_ value: Value) {
        self[Value.fieldName] = value.fieldValue
    }
}
