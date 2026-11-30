# ``RESTServiceContent``

Decode a response's content and encode a request's body, each by its media type.

## Overview

RESTServiceContent adds body encoding and decoding to ``/RESTService``'s client, as a product of
its own.

```swift
import RESTService
import RESTServiceContent
```

``Afluent/AsynchronousUnitOfWork/decode(type:decoder:)`` decodes a response's content into a
`Decodable` value, once its `Content-Type` is a media type the decoder reads, and throws
``ContentDecodingError`` when there is no content, the media type is another or the content
doesn't decode. The methods that take a body also take an `Encodable` one with an encoder, such as
``RESTService/RESTService/post(_:body:encoder:requestModifier:)``, and send the encoder's media
type as the `Content-Type`. JSON comes built in. ``ContentDecoder`` and ``ContentEncoder`` let you
add any other format in your own module. <doc:DecodingAndEncodingContent> covers all three.

The members a problem type adds to a ``/RESTService/ProblemDetails``, such as a balance, decode
into a type of yours with ``RESTService/ProblemDetails/extensions(as:decoder:)``.

## Topics

### Essentials

- <doc:DecodingAndEncodingContent>

### Decoding

- ``Afluent/AsynchronousUnitOfWork/decode(type:decoder:)``
- ``ContentDecoder``
- ``ContentDecodingError``

### Encoding

- ``ContentEncoder``
- ``RESTService/RESTService/request(_:method:body:encoder:requestModifier:)``
- ``RESTService/RESTService/post(_:body:encoder:requestModifier:)``
- ``RESTService/RESTService/put(_:body:encoder:requestModifier:)``
- ``RESTService/RESTService/patch(_:body:encoder:requestModifier:)``

### Problem details

- ``RESTService/ProblemDetails/extensions(as:decoder:)``
