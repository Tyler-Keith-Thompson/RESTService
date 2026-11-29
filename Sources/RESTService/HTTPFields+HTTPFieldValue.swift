import HTTPTypes

extension HTTPFields {
    /// The value of the field `type` reads, parsed, or `nil` when these fields don't include it.
    ///
    /// A field on more than one line is parsed once, its lines joined with a comma and a space
    /// (RFC 9110 §5.3).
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
    /// A field on more than one line is parsed once, its lines joined with a comma and a space
    /// (RFC 9110 §5.3).
    ///
    /// - Parameter type: The type of the field's value.
    /// - Returns: The parsed value, or `nil` when the field is absent.
    /// - Throws: The type's ``HTTPFieldValue/Failure`` when the field is present but malformed.
    /// - Complexity: O(*n*) in the number of fields, plus the parse.
    public func value<Value: HTTPFieldValue>(_ type: Value.Type) throws(Value.Failure) -> Value? where Value.Context == Void {
        try value(type, context: ())
    }
}
