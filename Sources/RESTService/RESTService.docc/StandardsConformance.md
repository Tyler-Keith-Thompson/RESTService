# Standards conformance

How the client meets each requirement of the standards it implements, clause by clause.

## Overview

This article is a conformance matrix. Each row quotes one requirement of a standard, a sentence
holding MUST, SHOULD or MAY (or their negations and synonyms), or one ABNF rule, exactly as the
standard writes it. Sentences are quoted whole; ABNF rules are quoted one per row, with their
line breaks folded into single spaces and their comments left out. Where a standard states a
rule without key words, as RFC 4291, RFC 5234 and RFC 7405 do throughout, RFC 6454 does for its
origin algorithm, RFC 7617 for the steps that build Basic credentials, and RFC 8187, RFC 4648 and
RFC 5646 for parts of their encodings, a row of kind Rule quotes the sentence or step. RFC 3986
writes its key words in lowercase; its section says which sentences it quotes. Rows are grouped by
the section that states them.

RESTService is a client, so a requirement on servers, origin servers, proxies, intermediaries or
caches doesn't apply to it. A requirement on recipients or user agents usually does. The client is
the `RESTService` module and its two transports, `RESTServiceURLSession` and
`RESTServiceAsyncHTTPClient`; what the transport's own HTTP stack does on the wire (connections,
framing, TLS, the HTTP version) belongs to `URLSession` or AsyncHTTPClient.

Each row has one of these statuses:

- Implemented: the client meets the clause. The evidence names the code, as a symbol link or a
  file under `Sources/`, and a test that exercises the clause: its file, under the `Tests/` target
  of the module it tests, and its name. For a MAY, implemented means the client's behavior is
  within what the clause permits, whether or not it takes the option; the evidence says which. A
  clause on a field the client never generates is met by a client that adds no fields of its own,
  which the evidence pins.
- Not applicable: the clause binds a role the client doesn't have (server-only, proxy-only,
  cache-only), binds the authors of specifications, or is outside the charter in `.kanban/triage.md`,
  whose decision (D) or non-goal (N) it names.
- Missing: the client doesn't do what the clause asks. Missing (untested) means the code appears
  to meet the clause but no test pins it.
- Deviates: the client does something the clause doesn't allow.

Every missing or deviating row names the backlog item (REST-n) that tracks it.

The article covers RFC 9110 and the status code RFCs it leans on: RFC 5789 (PATCH), RFC 6585
(428, 429, 431 and 511) and RFC 7725 (451). It also covers RFC 9111 (caching) and RFC 9112
(HTTP/1.1) as far as a client sees them, and the standards the client reads URLs and field values
with: RFC 3986 (URIs), RFC 6454 (origins), RFC 4291 (the text of an IPv6 address), and RFC 5234
and RFC 7405 (ABNF). Last come the authentication schemes and the encodings the typed
authentication and Link fields use: RFC 7617 (Basic), RFC 6750 (Bearer), RFC 7616 (Digest, as far
as RFC 9110's grammar reads it), RFC 8187 (encoded parameter values), RFC 4648 (base64) and
RFC 5646 (language tags). Its rows add up as follows, with the Missing (untested) rows counted as
Missing:

| Standard | Implemented | Not applicable | Missing | Deviates |
|---|---|---|---|---|
| RFC 9110 §§2–8 and 10–12 | 134 | 163 | 36 | 2 |
| RFC 9110 §§9 and 13–15 | 50 | 135 | 25 | 3 |
| RFC 5789 | 1 | 16 | 0 | 0 |
| RFC 6585 | 1 | 10 | 0 | 0 |
| RFC 7725 | 0 | 3 | 0 | 0 |
| RFC 9111 | 19 | 87 | 0 | 0 |
| RFC 9112 | 24 | 149 | 0 | 1 |
| RFC 3986 | 84 | 47 | 0 | 2 |
| RFC 6454 | 18 | 11 | 0 | 0 |
| RFC 4291 | 6 | 0 | 0 | 0 |
| RFC 5234 | 10 | 32 | 0 | 0 |
| RFC 7405 | 4 | 5 | 0 | 0 |
| RFC 7617 | 12 | 7 | 0 | 0 |
| RFC 6750 | 8 | 45 | 5 | 0 |
| RFC 7616 | 2 | 25 | 0 | 0 |
| RFC 8187 | 14 | 1 | 1 | 1 |
| RFC 4648 | 9 | 2 | 0 | 0 |
| RFC 5646 | 1 | 3 | 17 | 0 |
| Total | 397 | 741 | 84 | 9 |

## RFC 9110 §§2–8 and 10–12

RFC 9110, HTTP Semantics: conformance and syntax (§2), terminology (§3), identifiers (§4), fields
and their common rules (§5), the message abstraction (§6), routing (§7), representation data and
metadata (§8), message context fields (§10), the authentication framework (§11) and content
negotiation (§12). Methods (§9), conditional requests (§13), range requests (§14) and status codes
(§15) are in the next section.

### §2.2 Requirements Notation

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A sender MUST NOT generate protocol elements that do not match the grammar defined by the corresponding ABNF rules." | MUST NOT | Implemented | Every typed value serializes to its grammar, and its initializers throw for parts that can't be sent. ``MediaType/init(type:subtype:parameters:)``, ``HTTPTypes/HTTPFields/setValue(_:)``. `MediaTypeTests.swift`: "A type or subtype that is not a token throws MalformedMediaType"; `MediaTypePropertyTests.swift`: "Any media type serializes and parses back to the same type, subtype and parameters, in order" |
| "Within a given message, a sender MUST NOT generate protocol elements or syntax alternatives that are only allowed to be generated by participants in other roles (i.e., a role that the sender does not have for that message)." | MUST NOT | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "A recipient MAY employ such workarounds while remaining conformant to this protocol if the workarounds are limited to the implementations at fault." | MAY | Implemented | The client applies no workarounds; each parser follows its grammar exactly. `MediaTypeTests.swift`: "Whitespace around a parameter's = throws MalformedMediaType, as RFC 9110 §5.6.6 allows none" |

### §2.3 Length Requirements

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A recipient SHOULD parse a received protocol element defensively, with only marginal expectations that the element will conform to its ABNF grammar and fit within a reasonable buffer size." | SHOULD | Implemented | Every parser runs in linear time on hostile input, and each typed field has a fuzz target in `Fuzz/`. `WebLinksLinearTimeTests.swift`: "A Link of < and then 1 MB with no > fails in linear time: twice the bytes take less than three times as long"; `ConditionalRequestsLinearTimeTests.swift`: "An If-None-Match of 1 MB of commas parses in linear time: twice the commas take less than three times as long" |
| "At a minimum, a recipient MUST be able to parse and process protocol element lengths that are at least as long as the values that it generates for those same protocol elements in other messages." | MUST | Implemented | The parsers set no length limit, and every value a serializer writes parses back. `MediaTypePropertyTests.swift`: "Any media type serializes and parses back to the same type, subtype and parameters, in order" |

### §2.4 Error Handling

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A recipient MUST interpret a received protocol element according to the semantics defined for it by this specification, including extensions to this specification, unless the recipient has determined (through experience or configuration) that the sender incorrectly implements what is implied by those semantics." | MUST | Implemented | Each typed field reads its value as its own section defines it; see that field's rows. ``HTTPFieldValue``. `HTTPFieldValueTests.swift`: "A present field parses with the context passed" |
| "Unless noted otherwise, a recipient MAY attempt to recover a usable protocol element from an invalid construct." | MAY | Implemented | The typed parsers throw rather than guess at an invalid value, which the clause permits; delay-seconds past 2^31 is clamped rather than rejected. `RetryAfterTests.swift`: "Delay-seconds past 2^31 reads as 2^31, as RFC 9111 §1.2.2 reads delta-seconds too large to represent"; `MediaTypeTests.swift`: "A Content-Type field sent twice throws MalformedMediaType rather than picking one, per RFC 9110 §8.3" |

### §3.3 Connections, Clients, and Servers

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "As a result, a server MUST NOT assume that two requests on the same connection are from the same user agent unless the connection is secured and specific to that agent." | MUST NOT | Not applicable | Server-only. |

### §3.8 Caches

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Any client or server MAY employ a cache, though a cache cannot be used while acting as a tunnel." | MAY | Not applicable | Caching is left to the transport's cache, `URLCache` (D10). |

### §4.1 URI References

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `URI-reference = <URI-reference, see [URI], Section 4.1>` | ABNF | Implemented | ``Location``, through `Sources/RESTService/Extensions/URL+URIReference.swift`. `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation"; `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them" |
| `absolute-URI = <absolute-URI, see [URI], Section 4.3>` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them"; `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it"; `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written" |
| `relative-part = <relative-part, see [URI], Section 4.2>` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them"; `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it"; `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written" |
| `authority = <authority, see [URI], Section 3.2>` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them"; `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it"; `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written" |
| `uri-host = <host, see [URI], Section 3.2.2>` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them"; `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it"; `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written" |
| `port = <port, see [URI], Section 3.2.3>` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them"; `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it"; `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written" |
| `path-abempty = <path-abempty, see [URI], Section 3.3>` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them"; `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it"; `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written" |
| `segment = <segment, see [URI], Section 3.3>` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them"; `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it"; `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written" |
| `query = <query, see [URI], Section 3.4>` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them"; `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it"; `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written" |
| `absolute-path = 1*( "/" segment )` | ABNF | Missing | Used only by the partial-URI of Content-Location and Referer, which have no typed values. REST-94 |
| `partial-URI = relative-part [ "?" query ]` | ABNF | Missing | Used only by Content-Location and Referer, which have no typed values. REST-94 |
| "It is RECOMMENDED that all senders and recipients support, at a minimum, URIs with lengths of 8000 octets in protocol elements." | RECOMMENDED | Implemented | No length limit is set: each transport sends a target URI of 8000 octets and gets its answer, and ``Location`` reads a reference of 8000 octets whole. `URLSessionTransportSpecConformanceTests.swift`: "A request whose target URI is 8000 octets is sent whole and answered (RFC 9110 §4.1)"; `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A request whose target URI is 8000 octets is sent whole and answered (RFC 9110 §4.1)"; `LocationTests.swift`: "An absolute reference of 8000 octets reads whole, as RFC 9110 §4.1 recommends a recipient support" |

### §4.2.1 http URI Scheme

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `http-URI = "http" "://" authority path-abempty [ "?" query ]` | ABNF | Implemented | A request URL needs a scheme and a host, or throws ``RESTServiceError/invalidRequest``. `RESTServiceGetTests.swift`: "A URL without a scheme or host throws invalidRequest, and nothing is sent" |
| "A sender MUST NOT generate an "http" URI with an empty host identifier." | MUST NOT | Implemented | A request whose URL has no host throws ``RESTServiceError/invalidRequest`` before it is sent, in the client and in each transport. `RESTServiceConfigurationTests.swift`: "A relative URL resolved against a base URL with a scheme but no host throws invalidRequest and sends nothing"; `RESTServiceGetTests.swift`: "A URL without a scheme or host throws invalidRequest, and nothing is sent" |
| "A recipient that processes such a URI reference MUST reject it as invalid." | MUST | Implemented | ``Location`` throws ``MalformedLocation`` and ``WebLinks`` throws ``MalformedWebLink`` for an http or https reference with an empty host. `LocationTests.swift`: "An http or https reference with an empty host throws MalformedLocation, as RFC 9110 §4.2.1 and §4.2.2 say a recipient must reject it"; `WebLinksTests.swift`: "An http or https target with an empty host throws MalformedWebLink, as RFC 9110 §4.2.1 and §4.2.2 say a recipient must reject it" |

### §4.2.2 https URI Scheme

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `https-URI = "https" "://" authority path-abempty [ "?" query ]` | ABNF | Implemented | A request URL needs a scheme and a host, or throws ``RESTServiceError/invalidRequest``. `RESTServiceGetTests.swift`: "A URL without a scheme or host throws invalidRequest, and nothing is sent" |
| "A sender MUST NOT generate an "https" URI with an empty host identifier." | MUST NOT | Implemented | A request whose URL has no host throws ``RESTServiceError/invalidRequest`` before it is sent, in the client and in each transport. `RESTServiceConfigurationTests.swift`: "A relative URL resolved against a base URL with a scheme but no host throws invalidRequest and sends nothing"; `RESTServiceGetTests.swift`: "A URL without a scheme or host throws invalidRequest, and nothing is sent" |
| "A recipient that processes such a URI reference MUST reject it as invalid." | MUST | Implemented | ``Location`` throws ``MalformedLocation`` and ``WebLinks`` throws ``MalformedWebLink`` for an http or https reference with an empty host. `LocationTests.swift`: "An http or https reference with an empty host throws MalformedLocation, as RFC 9110 §4.2.1 and §4.2.2 say a recipient must reject it"; `WebLinksTests.swift`: "An http or https target with an empty host throws MalformedWebLink, as RFC 9110 §4.2.1 and §4.2.2 say a recipient must reject it" |
| "A client MUST ensure that its HTTP requests for an "https" resource are secured, prior to being communicated, and that it only accepts secured responses to those requests." | MUST | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |

### §4.2.3 http(s) Normalization and Comparison

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Two HTTP URIs that are equivalent after normalization (using any method) can be assumed to identify the same resource, and any HTTP component MAY perform normalization." | MAY | Implemented | The client compares origins after normalizing the scheme and host case and the default port (`Sources/RESTService/Client/Origin.swift`). `RESTServiceConfigurationTests.swift`: "An absolute URL to the base URL's origin, its default port written out and its host in capitals, gets the configured header fields" |
| "As a result, distinct resources SHOULD NOT be identified by HTTP URIs that are equivalent after normalization (using any method defined in Section 6.2 of [URI])." | SHOULD NOT | Not applicable | Origin server only. |

### §4.2.4 Deprecation of userinfo in http(s) URIs

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A sender MUST NOT generate the userinfo subcomponent (and its "@" delimiter) when an "http" or "https" URI reference is generated within a message as a target URI or field value." | MUST NOT | Implemented | swift-http-types builds a request's authority from the URL's host and port alone, so a request URL's userinfo reaches neither transport, and goes in neither the request target, Host nor any other field. `URLSessionTransportSpecConformanceTests.swift`: "A request URL's userinfo is sent in neither the request target nor any field, and the request is answered (RFC 9110 §4.2.4)"; `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A request URL's userinfo is sent in neither the request target nor any field, and the request is answered (RFC 9110 §4.2.4)" |
| "Before making use of an "http" or "https" URI reference received from an untrusted source, a recipient SHOULD parse for userinfo and treat its presence as an error; it is likely being used to obscure the authority for the sake of phishing attacks." | SHOULD | Implemented | ``Location`` and ``WebLinks`` throw for a reference that gives an `http` or `https` URL a userinfo. `LocationTests.swift`: "A reference giving an http or https URL a userinfo throws MalformedLocation, as RFC 9110 §4.2.4 makes it an error" |

### §4.3.2 http Origins

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "When an "http" URI is used within a context that calls for access to the indicated resource, a client MAY attempt access by resolving the host identifier to an IP address, establishing a TCP connection to that address on the indicated port, and sending over that connection an HTTP request message containing a request target that matches the client's target URI (Section 7.1)." | MAY | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |

### §4.3.3 https Origins

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "When an "https" URI is used within a context that calls for access to the indicated resource, a client MAY attempt access by resolving the host identifier to an IP address, establishing a TCP connection to that address on the indicated port, securing the connection end-to-end by successfully initiating TLS over TCP with confidentiality and integrity protection, and sending over that connection an HTTP request message containing a request target that matches the client's target URI (Section 7.1)." | MAY | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |

### §4.3.4 https Certificate Verification

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "To establish a secured connection to dereference a URI, a client MUST verify that the service's identity is an acceptable match for the URI's origin server." | MUST | Not applicable | Certificate verification is the transport's TLS stack, configured on the caller's `URLSession` or `HTTPClient` (N3). |
| "In general, a client MUST verify the service identity using the verification process defined in Section 6 of [RFC6125]." | MUST | Not applicable | Certificate verification is the transport's TLS stack, configured on the caller's `URLSession` or `HTTPClient` (N3). |
| "The client MUST construct a reference identity from the service's host: if the host is a literal IP address (Section 4.3.5), the reference identity is an IP-ID, otherwise the host is a name and the reference identity is a DNS-ID." | MUST | Not applicable | Certificate verification is the transport's TLS stack, configured on the caller's `URLSession` or `HTTPClient` (N3). |
| "A reference identity of type CN-ID MUST NOT be used by clients." | MUST NOT | Not applicable | Certificate verification is the transport's TLS stack, configured on the caller's `URLSession` or `HTTPClient` (N3). |
| "If the certificate is not valid for the target URI's origin, a user agent MUST either obtain confirmation from the user before proceeding (see Section 3.5) or terminate the connection with a bad certificate error." | MUST | Not applicable | Certificate verification is the transport's TLS stack, configured on the caller's `URLSession` or `HTTPClient` (N3). |
| "Automated clients MUST log the error to an appropriate audit log (if available) and SHOULD terminate the connection (with a bad certificate error)." | MUST, SHOULD | Not applicable | Certificate verification is the transport's TLS stack, configured on the caller's `URLSession` or `HTTPClient` (N3). |
| "Automated clients MAY provide a configuration setting that disables this check, but MUST provide a setting which enables it." | MUST, MAY | Not applicable | Certificate verification is the transport's TLS stack, configured on the caller's `URLSession` or `HTTPClient` (N3). |

### §5.1 Field Names

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `field-name = token` | ABNF | Implemented | A request's fields are an `HTTPFields`, each named by a swift-http-types `HTTPField.Name`, which is nil for a name that isn't a token, so no request can carry one. `HTTPFieldNameTests.swift`: "A field name that isn't a token has no HTTPField.Name, so no request can carry it (RFC 9110 §5.1)"; `HTTPFieldNameTests.swift`: "Any string is a field name exactly when it is one or more tchars, as a naive reading of the grammar has it" |
| "A proxy MUST forward unrecognized header fields unless the field name is listed in the Connection header field (Section 7.6.1) or the proxy is specifically configured to block, or otherwise transform, such fields." | MUST | Not applicable | Proxy or intermediary only. |
| "Other recipients SHOULD ignore unrecognized header and trailer fields." | SHOULD | Implemented | Every field, recognized or not, reaches the caller unchanged; only a typed value the caller asks for is parsed. `URLSessionTransportContractTests.swift`: "Any status, header field and body the server answers with reach the answer unchanged" |

### §5.3 Field Order

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A recipient MAY combine multiple field lines within a field section that have the same field name into one field line, without changing the semantics of the message, by appending each subsequent field line value to the initial field line value in order, separated by a comma (",") and optional whitespace (OWS, defined in Section 5.6.3)." | MAY | Implemented | ``HTTPTypes/HTTPFields/value(_:context:)`` joins a field's lines with a comma and a space before parsing. `HTTPFieldValueTests.swift`: "A list-valued field on several lines parses as one list, in line order" |
| "The order in which field lines with the same name are received is therefore significant to the interpretation of the field value; a proxy MUST NOT change the order of these field line values when forwarding a message." | MUST NOT | Not applicable | Proxy or intermediary only. |
| "This means that, aside from the well-known exception noted below, a sender MUST NOT generate multiple field lines with the same name in a message (whether in the headers or trailers) or append a field line when a field line of the same name already exists in the message, unless that field's definition allows multiple field line values to be recombined as a comma-separated list (i.e., at least one alternative of the field's definition allows a comma-separated list, such as an ABNF rule of #(values) defined in Section 5.6.1)." | MUST NOT | Implemented | ``HTTPTypes/HTTPFields/setValue(_:)`` replaces every line of a field rather than appending one. `HTTPFieldValueTests.swift`: "setValue replaces every line of the type's field" |
| "A server MUST NOT apply a request to the target resource until it receives the entire request header section, since later header field lines might include conditionals, authentication credentials, or deliberately misleading duplicate header fields that could impact request processing." | MUST NOT | Not applicable | Server-only. |

### §5.4 Field Limits

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A server that receives a request header field line, field value, or set of fields larger than it wishes to process MUST respond with an appropriate 4xx (Client Error) status code." | MUST | Not applicable | Server-only. |
| "A client MAY discard or truncate received field lines that are larger than the client wishes to process if the field semantics are such that the dropped value(s) can be safely ignored without changing the message framing or response semantics." | MAY | Implemented | The client keeps every field line it receives, which the clause permits. `URLSessionTransportContractTests.swift`: "Any status, header field and body the server answers with reach the answer unchanged" |

### §5.5 Field Values

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `field-value = *field-content` | ABNF | Implemented | swift-http-types legalizes a field value as the field is made, replacing each control character but HTAB with SP and trimming whitespace at either end, and each typed parser checks its own grammar, so a request carries only field-content. `URLSessionTransportSpecConformanceTests.swift`: "A field value holding CR, LF or NUL is sent with each replaced by SP, so no field line is split or injected (RFC 9110 §5.5)"; `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A field value holding CR, LF or NUL is sent with each replaced by SP, so no field line is split or injected (RFC 9110 §5.5)" |
| `field-content = field-vchar [ 1*( SP / HTAB / field-vchar ) field-vchar ]` | ABNF | Implemented | swift-http-types legalizes a field value as the field is made, replacing each control character but HTAB with SP and trimming whitespace at either end, and each typed parser checks its own grammar, so a request carries only field-content. `URLSessionTransportSpecConformanceTests.swift`: "A field value holding CR, LF or NUL is sent with each replaced by SP, so no field line is split or injected (RFC 9110 §5.5)"; `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A field value holding CR, LF or NUL is sent with each replaced by SP, so no field line is split or injected (RFC 9110 §5.5)" |
| `field-vchar = VCHAR / obs-text` | ABNF | Implemented | swift-http-types legalizes a field value as the field is made, replacing each control character but HTAB with SP and trimming whitespace at either end, and each typed parser checks its own grammar, so a request carries only field-content. `URLSessionTransportSpecConformanceTests.swift`: "A field value holding CR, LF or NUL is sent with each replaced by SP, so no field line is split or injected (RFC 9110 §5.5)"; `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A field value holding CR, LF or NUL is sent with each replaced by SP, so no field line is split or injected (RFC 9110 §5.5)" |
| `obs-text = %x80-FF` | ABNF | Deviates | obs-text that isn't UTF-8 becomes U+FFFD before a typed parser reads it. REST-101 |
| "When a specific version of HTTP allows such whitespace to appear in a message, a field parsing implementation MUST exclude such whitespace prior to evaluating the field value." | MUST | Implemented | Each typed parser skips spaces and tabs around the whole value. `MediaTypeTests.swift`: "Spaces and tabs around the whole value are ignored"; `RetryAfterTests.swift`: "Spaces and tabs around the value are ignored" |
| "Specifications for newly defined fields SHOULD limit their values to visible US-ASCII octets (VCHAR), SP, and HTAB." | SHOULD | Not applicable | A requirement on specifications that define fields, not on implementations. |
| "A recipient SHOULD treat other allowed octets in field content (i.e., obs-text) as opaque data." | SHOULD | Deviates | Typed values parse `HTTPFields`' UTF-8 `String` view, so obs-text that isn't UTF-8 (a Latin-1 byte) reaches the parser as U+FFFD and can't be read or sent back as it was. ``HTTPFieldValue``. REST-101 |
| "Field values containing CR, LF, or NUL characters are invalid and dangerous, due to the varying ways that implementations might parse and interpret those characters; a recipient of CR, LF, or NUL within a field value MUST either reject the message or replace each of those characters with SP before further processing or forwarding of that message." | MUST | Implemented | The URLSession transport reads a response's fields through swift-http-types, which replaces each CR, LF and NUL with SP; Apple's `HTTPURLResponse` leaves out a field whose value holds a CR or LF outside obs-fold before the transport sees it. AsyncHTTPClient's HTTP/1.1 parser rejects the message, which reaches the caller as `TransportFailure.other`. `URLSessionTransportSpecConformanceTests.swift`: "A response field value holding CR, LF or NUL reaches the caller with each replaced by SP, or not at all, and injects no field (RFC 9110 §5.5)"; `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A response field value holding CR, LF or NUL is rejected: the caller gets TransportFailure.other, never the value (RFC 9110 §5.5)" |
| "Field values containing other CTL characters are also invalid; however, recipients MAY retain such characters for the sake of robustness when they appear within a safe context (e.g., an application-specific quoted string that will not be processed by any downstream HTTP parser)." | MAY | Implemented | The typed parsers reject control characters, which the clause permits. `MediaTypeTests.swift`: "A control character in a quoted-string throws MalformedMediaType" |

### §5.6.1.1 Sender Requirements

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "In any production that uses the list construct, a sender MUST NOT generate empty list elements." | MUST NOT | Implemented | List serializers join elements with a comma and a space and never write an empty one. `IfMatchTests.swift`: "any is sent as *, and tags separated by a comma and a space"; `WWWAuthenticateTests.swift`: "Challenges serialize in order, a realm quoted, and parse back" |
| `1#element => element *( OWS "," OWS element )` | ABNF | Implemented | Every list serializer joins its elements this way. `IfMatchTests.swift`: "any is sent as *, and tags separated by a comma and a space"; `WWWAuthenticateTests.swift`: "Challenges serialize in order, a realm quoted, and parse back" |
| `#element => [ 1#element ]` | ABNF | Implemented | An empty list serializes as an empty value, and any other as 1#element. `WebLinksTests.swift`: "The empty list serializes as an empty value"; `IfMatchTests.swift`: "any is sent as *, and tags separated by a comma and a space" |
| `<n>#<m>element => element <n-1>*<m-1>( OWS "," OWS element )` | ABNF | Not applicable | No field the client reads or writes bounds a list's length beyond 1#. |

### §5.6.1.2 Recipient Requirements

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A recipient MUST parse and ignore a reasonable number of empty list elements: enough to handle common mistakes by senders that merge values, but not so much that they could be used as a denial-of-service mechanism." | MUST | Implemented | `HeaderFields/Parsing/CommaSeparatedList.swift` skips empty elements at a byte test each, so a run of them costs no more than other bytes. `IfMatchTests.swift`: "Optional whitespace around commas, and empty elements, are skipped (RFC 9110 §5.6.1.2)"; `ConditionalRequestsLinearTimeTests.swift`: "An If-None-Match of 1 MB of commas parses in linear time: twice the commas take less than three times as long" |
| "In other words, a recipient MUST accept lists that satisfy the following syntax:" | MUST | Implemented | `HeaderFields/Parsing/CommaSeparatedList.swift`. `IfMatchTests.swift`: "Optional whitespace around commas, and empty elements, are skipped (RFC 9110 §5.6.1.2)"; `IfMatchTests.swift`: "A value with no tags is the empty list" |
| `#element => [ element ] *( OWS "," OWS [ element ] )` | ABNF | Implemented | `HeaderFields/Parsing/CommaSeparatedList.swift`. `IfMatchTests.swift`: "Optional whitespace around commas, and empty elements, are skipped (RFC 9110 §5.6.1.2)"; `IfMatchTests.swift`: "A value with no tags is the empty list" |
| `example-list = 1#example-list-elmt` | ABNF | Not applicable | An example production, not a protocol element. Its valid and invalid values are among the cases of `IfMatchTests.swift`: "Optional whitespace around commas, and empty elements, are skipped (RFC 9110 §5.6.1.2)"; `IfMatchTests.swift`: "A value with no tags is the empty list" |
| `example-list-elmt = token` | ABNF | Not applicable | An example production, not a protocol element. Its valid and invalid values are among the cases of `IfMatchTests.swift`: "Optional whitespace around commas, and empty elements, are skipped (RFC 9110 §5.6.1.2)"; `IfMatchTests.swift`: "A value with no tags is the empty list" |

### §5.6.2 Tokens

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `token = 1*tchar` | ABNF | Implemented | `HeaderFields/Parsing/Token.swift`. `MediaTypeTests.swift`: "Every tchar may appear in a token"; `MediaTypeTests.swift`: "A character no token holds throws MalformedMediaType" |
| tchar = "\!" / "\#" / "$" / "%" / "\&" / "'" / "\*" / "+" / "-" / "." / "^" / "\_" / "\`" / "\|" / "~" / DIGIT / ALPHA | ABNF | Implemented | `HeaderFields/Parsing/Token.swift`. `MediaTypeTests.swift`: "Every tchar may appear in a token"; `MediaTypeTests.swift`: "A character no token holds throws MalformedMediaType" |

### §5.6.3 Whitespace

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "For protocol elements where optional whitespace is preferred to improve readability, a sender SHOULD generate the optional whitespace as a single SP; otherwise, a sender SHOULD NOT generate optional whitespace except as needed to overwrite invalid or unwanted protocol elements during in-place message filtering." | SHOULD NOT, SHOULD | Implemented | Lists are joined with a comma and a single SP, and media type parameters follow their `;` with no whitespace. `IfMatchTests.swift`: "any is sent as *, and tags separated by a comma and a space"; `MediaTypeTests.swift`: "A media type serializes as type/subtype, then ;name=value for each parameter, in order" |
| "A sender SHOULD generate RWS as a single SP." | SHOULD | Not applicable | No field the client serializes has RWS; it appears in the product fields of REST-97. |
| "Any content known to be defined as OWS or RWS MAY be replaced with a single SP before interpreting it or forwarding the message downstream." | MAY | Implemented | Every parser reads OWS as nothing between tokens (`HeaderFields/Parsing/OptionalWhitespace.swift`). `MediaTypeTests.swift`: "Spaces and tabs around each ; are optional whitespace" |
| "A sender MUST NOT generate BWS in messages." | MUST NOT | Implemented | An auth-param serializes as `name=value`, with no whitespace around `=`. `AuthorizationTests.swift`: "Parameters serialize as tokens when they are, quoted otherwise, and a realm always quoted" |
| "A recipient MUST parse for such bad whitespace and remove it before interpreting the protocol element." | MUST | Implemented | ``AuthenticationParameter`` reads BWS around `=` and drops it. `AuthorizationTests.swift`: "Parameters parse in order, in either form, with BWS around = and empty elements skipped" |
| "Any content known to be defined as BWS MAY be removed before interpreting it or forwarding the message downstream." | MAY | Implemented | ``AuthenticationParameter`` reads BWS around `=` and drops it. `AuthorizationTests.swift`: "Parameters parse in order, in either form, with BWS around = and empty elements skipped" |
| `OWS = *( SP / HTAB )` | ABNF | Implemented | `HeaderFields/Parsing/OptionalWhitespace.swift`. `MediaTypeTests.swift`: "Spaces and tabs around each ; are optional whitespace" |
| `RWS = 1*( SP / HTAB )` | ABNF | Missing | No parser reads RWS; it belongs to the product fields. REST-97 |
| `BWS = OWS` | ABNF | Implemented | `OptionalWhitespace.swift`, around an auth-param's `=`. `AuthorizationTests.swift`: "Parameters parse in order, in either form, with BWS around = and empty elements skipped" |

### §5.6.4 Quoted Strings

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `quoted-string = DQUOTE *( qdtext / quoted-pair ) DQUOTE` | ABNF | Implemented | `HeaderFields/Parsing/QuotedString.swift`. `MediaTypeTests.swift`: "A quoted-string is read without its quotes, each quoted-pair as the character after the backslash"; `MediaTypeTests.swift`: "A quoted-string may be empty, and may hold delimiters, spaces, tabs and obs-text" |
| `qdtext = HTAB / SP / %x21 / %x23-5B / %x5D-7E / obs-text` | ABNF | Implemented | `QuotedString.swift`. `MediaTypeTests.swift`: "A quoted-string may be empty, and may hold delimiters, spaces, tabs and obs-text"; `MediaTypeTests.swift`: "A control character in a quoted-string throws MalformedMediaType" |
| "Recipients that process the value of a quoted-string MUST handle a quoted-pair as if it were replaced by the octet following the backslash." | MUST | Implemented | `HeaderFields/Parsing/QuotedString.swift`. `MediaTypeTests.swift`: "A quoted-string is read without its quotes, each quoted-pair as the character after the backslash" |
| `quoted-pair = "\" ( HTAB / SP / VCHAR / obs-text )` | ABNF | Implemented | `QuotedString.swift`. `MediaTypeTests.swift`: "A quoted-pair may escape any visible character, a space or a tab, which then reads as itself" |
| "A sender SHOULD NOT generate a quoted-pair in a quoted-string except where necessary to quote DQUOTE and backslash octets occurring within that string." | SHOULD NOT | Implemented | A quoted-string escapes only `"` and `\`. `MediaTypeTests.swift`: "A value that is not a token is quoted, escaping only " and \" |
| "A sender SHOULD NOT generate a quoted-pair in a comment except where necessary to quote parentheses ["(" and ")"] and backslash octets occurring within that comment." | SHOULD NOT | Not applicable | The client serializes no comment; comments appear in the product fields of REST-97. |

### §5.6.5 Comments

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `comment = "(" *( ctext / quoted-pair / comment ) ")"` | ABNF | Missing | No parser reads a comment. REST-97 |
| `ctext = HTAB / SP / %x21-27 / %x2A-5B / %x5D-7E / obs-text` | ABNF | Missing | No parser reads a comment. REST-97 |

### §5.6.6 Parameters

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `parameters = *( OWS ";" OWS [ parameter ] )` | ABNF | Implemented | ``MediaType``. `MediaTypeTests.swift`: "Spaces and tabs around each ; are optional whitespace"; `MediaTypeTests.swift`: "A ; with no parameter after it is skipped, as RFC 9110 §5.6.6 makes the parameter optional" |
| `parameter = parameter-name "=" parameter-value` | ABNF | Implemented | ``MediaType/Parameter``. `MediaTypeTests.swift`: "application/json; charset=utf-8 parses to its type, subtype and a charset parameter"; `MediaTypeTests.swift`: "Whitespace around a parameter's = throws MalformedMediaType, as RFC 9110 §5.6.6 allows none" |
| `parameter-name = token` | ABNF | Implemented | ``MediaType/Parameter/name``. `MediaTypeTests.swift`: "Every tchar may appear in a token" |
| `parameter-value = ( token / quoted-string )` | ABNF | Implemented | ``MediaType/Parameter/value``. `MediaTypeTests.swift`: "A quoted token and the token are the same value" |

### §5.6.7 Date/Time Formats

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `HTTP-date = IMF-fixdate / obs-date` | ABNF | Implemented | `HeaderFields/Dates/HTTPDate.swift`. `HTTPDateFieldTests.swift`: "Each of the three HTTP-date forms parses to the same instant"; `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter" |
| "A recipient that parses a timestamp value in an HTTP field MUST accept all three HTTP-date formats." | MUST | Implemented | `HeaderFields/Dates/HTTPDate.swift`, behind ``OriginationDate``, ``LastModified``, ``RetryAfter``, ``IfModifiedSince`` and ``IfUnmodifiedSince``. `HTTPDateFieldTests.swift`: "Each of the three HTTP-date forms parses to the same instant"; `RetryAfterTests.swift`: "Wed, 21 Oct 2015 07:28:00 GMT parses as that date in each of the three forms" |
| "When a sender generates a field that contains one or more timestamps defined as HTTP-date, the sender MUST generate those timestamps in the IMF-fixdate format." | MUST | Implemented | Every date is written as an IMF-fixdate. `HTTPDateFieldTests.swift`: "A date is sent as an IMF-fixdate"; `RetryAfterTests.swift`: "An HTTP-date serializes as an IMF-fixdate, whichever form it was parsed from" |
| `IMF-fixdate = day-name "," SP date1 SP time-of-day SP GMT` | ABNF | Implemented | `HTTPDate.swift`. `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter"; `HTTPDateFieldTests.swift`: "Any four-digit year parses, 0000, 1899 and 9999 included" |
| `day-name = %s"Mon" / %s"Tue" / %s"Wed" / %s"Thu" / %s"Fri" / %s"Sat" / %s"Sun"` | ABNF | Implemented | `HTTPDate.swift`. `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter"; `HTTPDateFieldTests.swift`: "Any four-digit year parses, 0000, 1899 and 9999 included" |
| `date1 = day SP month SP year` | ABNF | Implemented | `HTTPDate.swift`. `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter"; `HTTPDateFieldTests.swift`: "Any four-digit year parses, 0000, 1899 and 9999 included" |
| `day = 2DIGIT` | ABNF | Implemented | `HTTPDate.swift`. `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter"; `HTTPDateFieldTests.swift`: "Any four-digit year parses, 0000, 1899 and 9999 included" |
| `month = %s"Jan" / %s"Feb" / %s"Mar" / %s"Apr" / %s"May" / %s"Jun" / %s"Jul" / %s"Aug" / %s"Sep" / %s"Oct" / %s"Nov" / %s"Dec"` | ABNF | Implemented | `HTTPDate.swift`. `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter"; `HTTPDateFieldTests.swift`: "Any four-digit year parses, 0000, 1899 and 9999 included" |
| `year = 4DIGIT` | ABNF | Implemented | `HTTPDate.swift`. `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter"; `HTTPDateFieldTests.swift`: "Any four-digit year parses, 0000, 1899 and 9999 included" |
| `GMT = %s"GMT"` | ABNF | Implemented | `HTTPDate.swift`. `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter"; `HTTPDateFieldTests.swift`: "Any four-digit year parses, 0000, 1899 and 9999 included" |
| `time-of-day = hour ":" minute ":" second` | ABNF | Implemented | `HTTPDate.swift`. `RetryAfterTests.swift`: "Days, hours, minutes and seconds parse at both ends of their ranges"; `RetryAfterTests.swift`: "A leap second, 23:59:60, parses as the next day's 00:00:00" |
| `hour = 2DIGIT` | ABNF | Implemented | `HTTPDate.swift`. `RetryAfterTests.swift`: "Days, hours, minutes and seconds parse at both ends of their ranges"; `RetryAfterTests.swift`: "A leap second, 23:59:60, parses as the next day's 00:00:00" |
| `minute = 2DIGIT` | ABNF | Implemented | `HTTPDate.swift`. `RetryAfterTests.swift`: "Days, hours, minutes and seconds parse at both ends of their ranges"; `RetryAfterTests.swift`: "A leap second, 23:59:60, parses as the next day's 00:00:00" |
| `second = 2DIGIT` | ABNF | Implemented | `HTTPDate.swift`. `RetryAfterTests.swift`: "Days, hours, minutes and seconds parse at both ends of their ranges"; `RetryAfterTests.swift`: "A leap second, 23:59:60, parses as the next day's 00:00:00" |
| `obs-date = rfc850-date / asctime-date` | ABNF | Implemented | `HeaderFields/Dates/HTTPDate.swift`. `HTTPDateFieldTests.swift`: "Each of the three HTTP-date forms parses to the same instant"; `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter" |
| `rfc850-date = day-name-l "," SP date2 SP time-of-day SP GMT` | ABNF | Implemented | `HeaderFields/Dates/HTTPDate.swift`. `HTTPDateFieldTests.swift`: "Each of the three HTTP-date forms parses to the same instant"; `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter" |
| `date2 = day "-" month "-" 2DIGIT` | ABNF | Implemented | `HeaderFields/Dates/HTTPDate.swift`. `HTTPDateFieldTests.swift`: "Each of the three HTTP-date forms parses to the same instant"; `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter" |
| `day-name-l = %s"Monday" / %s"Tuesday" / %s"Wednesday" / %s"Thursday" / %s"Friday" / %s"Saturday" / %s"Sunday"` | ABNF | Implemented | `HeaderFields/Dates/HTTPDate.swift`. `HTTPDateFieldTests.swift`: "Each of the three HTTP-date forms parses to the same instant"; `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter" |
| `asctime-date = day-name SP date3 SP time-of-day SP year` | ABNF | Implemented | `HeaderFields/Dates/HTTPDate.swift`. `HTTPDateFieldTests.swift`: "Each of the three HTTP-date forms parses to the same instant"; `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter" |
| `date3 = month SP ( 2DIGIT / ( SP 1DIGIT ))` | ABNF | Implemented | `HeaderFields/Dates/HTTPDate.swift`. `HTTPDateFieldTests.swift`: "Each of the three HTTP-date forms parses to the same instant"; `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter" |
| "A sender MUST NOT generate additional whitespace in an HTTP-date beyond that specifically included as SP in the grammar." | MUST NOT | Implemented | The IMF-fixdate serializer writes single spaces only. `RetryAfterPropertyTests.swift`: "An HTTP-date serializes as the reference's IMF-fixdate, and its RFC 850 and asctime forms parse to it" |
| "Recipients of a timestamp value in rfc850-date format, which uses a two-digit year, MUST interpret a timestamp that appears to be more than 50 years in the future as representing the most recent year in the past that had the same last two digits." | MUST | Implemented | `HeaderFields/Dates/GregorianDateTime+HTTPDate.swift`. `HTTPDateFieldTests.swift`: "An RFC 850 year more than 50 years after receipt is the most recent past year with those digits" |

### §6 Message Abstraction

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "However, a client MUST retain knowledge of the request when parsing, interpreting, or caching a corresponding response." | MUST | Implemented | A response is answered with the request it answers: a HEAD response's body is dropped, and its framing is read for that method. `RESTServiceTransportTests.swift`: "A HEAD answer's body is dropped, and its status and fields are kept" |

### §6.2 Control Data

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A client SHOULD send a request version equal to the highest version to which the client is conformant and whose major version is no higher than the highest version supported by the server, if this is known." | SHOULD | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "A client MUST NOT send a version to which it is not conformant." | MUST NOT | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "A client MAY send a lower request version if it is known that the server incorrectly implements the HTTP specification, but only after the client has attempted at least one normal request and determined from the response status code or header fields (e.g., Server) that the server improperly handles higher request versions." | MAY | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "A server SHOULD send a response version equal to the highest version to which the server is conformant that has a major version less than or equal to the one received in the request." | SHOULD | Not applicable | Server-only. |
| "A server MUST NOT send a version to which it is not conformant." | MUST NOT | Not applicable | Server-only. |
| "A recipient that receives a message with a major version number that it implements and a minor version number higher than what it implements SHOULD process the message as if it were in the highest minor version within that major version to which the recipient is conformant." | SHOULD | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |

### §6.5.1 Limitations on Use of Trailers

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A sender MUST NOT generate a trailer field unless the sender knows the corresponding header field name's definition permits the field to be sent in trailers." | MUST NOT | Not applicable | The client sends no trailer fields, and the transports' stacks handle trailer sections (N3). |
| "A recipient MUST NOT merge a trailer field into a header section unless the recipient understands the corresponding header field definition and that definition explicitly permits and defines how trailer field values can be safely merged." | MUST NOT | Not applicable | Trailer sections are handled by the transports' stacks, and the client is handed header fields only (N3). |
| "Because of the potential for trailer fields to be discarded in transit, a server SHOULD NOT generate trailer fields that it believes are necessary for the user agent to receive." | SHOULD NOT | Not applicable | Server-only. |

### §6.5.2 Processing Trailer Fields

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Trailer fields that might be generated more than once during a message MUST be defined as a list-based field even if each member value is only processed once per field line received." | MUST | Not applicable | A requirement on specifications that define fields, not on implementations. |
| "At the end of a message, a recipient MAY treat the set of received trailer fields as a data structure of name/value pairs, similar to (but separate from) the header fields." | MAY | Not applicable | Trailer sections are handled by the transports' stacks, and the client is handed header fields only (N3). |

### §6.6.1 Date

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Date = HTTP-date` | ABNF | Implemented | ``OriginationDate``. `OriginationDateTests.swift`: "Each of the three HTTP-date forms parses to the same instant"; `OriginationDateTests.swift`: "A value that is no HTTP-date throws MalformedHTTPDate"; `OriginationDatePropertyTests.swift`: "An instant's IMF-fixdate, RFC 850 and asctime forms, as the reference writes them, parse to it" |
| "A sender that generates a Date header field SHOULD generate its field value as the best available approximation of the date and time of message generation." | SHOULD | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "An origin server with a clock (as defined in Section 5.6.7) MUST generate a Date header field in all 2xx (Successful), 3xx (Redirection), and 4xx (Client Error) responses, and MAY generate a Date header field in 1xx (Informational) and 5xx (Server Error) responses." | MUST, MAY | Not applicable | Origin server only. |
| "An origin server without a clock MUST NOT generate a Date header field." | MUST NOT | Not applicable | Origin server only. |
| "A recipient with a clock that receives a response message without a Date header field MUST record the time it was received and append a corresponding Date header field to the message's header section if it is cached or forwarded downstream." | MUST | Not applicable | The client neither caches nor forwards a response; caching is left to the transport's cache (D10). |
| "A recipient with a clock that receives a response with an invalid Date header field value MAY replace that value with the time that response was received." | MAY | Implemented | When a response's Date doesn't parse as an ``OriginationDate``, the rate-limit operator measures a Retry-After date from when the response arrived instead. ``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``. `RespondToRateLimitingTests.swift`: "Without a Date field that parses, a Retry-After date long past, measured from when the response arrived, is sent again at once" |
| "A user agent MAY send a Date header field in a request, though generally will not do so unless it is believed to convey useful information to the server." | MAY | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |

### §6.6.2 Trailer

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Trailer = #field-name` | ABNF | Not applicable | Trailer sections are the transport's stack (N3). |
| "A sender that intends to generate one or more trailer fields in a message SHOULD generate a Trailer header field in the header section of that message to indicate which fields might be present in the trailers." | SHOULD | Not applicable | The client sends no trailer fields, and the transports' stacks handle trailer sections (N3). |

### §7.1 Determining the Target Resource

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "These forms MUST NOT be used with other methods." | MUST NOT | Implemented | The client never sends the authority or asterisk form: a CONNECT throws ``RESTServiceError/invalidRequest``, and so does an OPTIONS for `*`, which has no URL. `RESTServiceTransportTests.swift`: "A CONNECT, and a TRACE with content, throw invalidRequest without reaching the transport" |

### §7.2 Host and :authority

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Host = uri-host [ ":" port ]` | ABNF | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "A user agent MUST generate a Host header field in a request unless it sends that information as an ":authority" pseudo-header field." | MUST | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "A user agent that sends Host SHOULD send it as the first field in the header section of a request." | SHOULD | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |

### §7.4 Rejecting Misdirected Requests

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Unless the connection is from a trusted gateway, an origin server MUST reject a request if any scheme-specific requirements for the target URI are not met." | MUST | Not applicable | Origin server only. |
| "In particular, a request for an "https" resource MUST be rejected unless it has been received over a connection that has been secured via a certificate valid for that target URI's origin, as defined by Section 4.2.2." | MUST | Not applicable | Origin server only. |

### §7.5 Response Correlation

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A client that receives a response while it is still sending the associated request SHOULD continue sending that request unless it receives an explicit indication to the contrary (see, e.g., Section 9.5 of [HTTP/1.1] and Section 6.4 of [HTTP/2])." | SHOULD | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |

### §7.6 Message Forwarding

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "An intermediary not acting as a tunnel MUST implement the Connection header field, as specified in Section 7.6.1, and exclude fields from being forwarded that are only intended for the incoming connection." | MUST | Not applicable | Proxy or intermediary only. |
| "An intermediary MUST NOT forward a message to itself unless it is protected from an infinite request loop." | MUST NOT | Not applicable | Proxy or intermediary only. |

### §7.6.1 Connection

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Connection = #connection-option` | ABNF | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| `connection-option = token` | ABNF | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "When a field aside from Connection is used to supply control information for or about the current connection, the sender MUST list the corresponding field name within the Connection header field." | MUST | Not applicable | Connection management is the transport's stack (N3). |
| "Intermediaries MUST parse a received Connection header field before a message is forwarded and, for each connection-option in this field, remove any header or trailer field(s) from the message with the same name as the connection-option, and then remove the Connection header field itself (or replace it with the intermediary's own control options for the forwarded message)." | MUST | Not applicable | Proxy or intermediary only. |
| "Furthermore, intermediaries SHOULD remove or replace fields that are known to require removal before forwarding, whether or not they appear as a connection-option, after applying those fields' semantics." | SHOULD | Not applicable | Proxy or intermediary only. |
| "A sender MUST NOT send a connection option corresponding to a field that is intended for all recipients of the content." | MUST NOT | Not applicable | Connection management is the transport's stack (N3). |

### §7.6.2 Max-Forwards

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Max-Forwards = 1*DIGIT` | ABNF | Not applicable | Proxy or intermediary only. |
| "Each intermediary that receives a TRACE or OPTIONS request containing a Max-Forwards header field MUST check and update its value prior to forwarding the request." | MUST | Not applicable | Proxy or intermediary only. |
| "If the received value is zero (0), the intermediary MUST NOT forward the request; instead, the intermediary MUST respond as the final recipient." | MUST NOT, MUST | Not applicable | Proxy or intermediary only. |
| "If the received Max-Forwards value is greater than zero, the intermediary MUST generate an updated Max-Forwards field in the forwarded message with a field value that is the lesser of a) the received value decremented by one (1) or b) the recipient's maximum supported value for Max-Forwards." | MUST | Not applicable | Proxy or intermediary only. |
| "A recipient MAY ignore a Max-Forwards header field received with any other request methods." | MAY | Not applicable | Proxy or intermediary only. |

### §7.6.3 Via

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Via = #( received-protocol RWS received-by [ RWS comment ] )` | ABNF | Not applicable | Proxy or intermediary only. |
| `received-protocol = [ protocol-name "/" ] protocol-version` | ABNF | Not applicable | Proxy or intermediary only. |
| `received-by = pseudonym [ ":" port ]` | ABNF | Not applicable | Proxy or intermediary only. |
| `pseudonym = token` | ABNF | Not applicable | Proxy or intermediary only. |
| "A proxy MUST send an appropriate Via header field, as described below, in each message that it forwards." | MUST | Not applicable | Proxy or intermediary only. |
| "An HTTP-to-HTTP gateway MUST send an appropriate Via header field in each inbound request message and MAY send a Via header field in forwarded response messages." | MUST, MAY | Not applicable | Proxy or intermediary only. |
| "However, if the real host is considered to be sensitive information, a sender MAY replace it with a pseudonym." | MAY | Not applicable | Proxy or intermediary only. |
| "If a port is not provided, a recipient MAY interpret that as meaning it was received on the default port, if any, for the received-protocol." | MAY | Not applicable | Proxy or intermediary only. |
| "A sender MAY generate comments to identify the software of each recipient, analogous to the User-Agent and Server header fields." | MAY | Not applicable | Proxy or intermediary only. |
| "However, comments in Via are optional, and a recipient MAY remove them prior to forwarding the message." | MAY | Not applicable | Proxy or intermediary only. |
| "An intermediary used as a portal through a network firewall SHOULD NOT forward the names and ports of hosts within the firewall region unless it is explicitly enabled to do so." | SHOULD NOT | Not applicable | Proxy or intermediary only. |
| "If not enabled, such an intermediary SHOULD replace each received-by host of any host behind the firewall by an appropriate pseudonym for that host." | SHOULD | Not applicable | Proxy or intermediary only. |
| "An intermediary MAY combine an ordered subsequence of Via header field list members into a single member if the entries have identical received-protocol values." | MAY | Not applicable | Proxy or intermediary only. |
| "A sender SHOULD NOT combine multiple list members unless they are all under the same organizational control and the hosts have already been replaced by pseudonyms." | SHOULD NOT | Not applicable | Proxy or intermediary only. |
| "A sender MUST NOT combine members that have different received-protocol values." | MUST NOT | Not applicable | Proxy or intermediary only. |

### §7.7 Message Transformations

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If a proxy receives a target URI with a host name that is not a fully qualified domain name, it MAY add its own domain to the host name it received when forwarding the request." | MAY | Not applicable | Proxy or intermediary only. |
| "A proxy MUST NOT change the host name if the target URI contains a fully qualified domain name." | MUST NOT | Not applicable | Proxy or intermediary only. |
| "A proxy MUST NOT modify the "absolute-path" and "query" parts of the received target URI when forwarding it to the next inbound server except as required by that forwarding protocol." | MUST NOT | Not applicable | Proxy or intermediary only. |
| "A proxy MUST NOT transform the content (Section 6.4) of a response message that contains a no-transform cache directive (Section 5.2.2.6 of [CACHING])." | MUST NOT | Not applicable | Proxy or intermediary only. |
| "A proxy MAY transform the content of a message that does not contain a no-transform cache directive." | MAY | Not applicable | Proxy or intermediary only. |
| "A proxy SHOULD NOT modify header fields that provide information about the endpoints of the communication chain, the resource state, or the selected representation (other than the content) unless the field's definition specifically allows such modification or the modification is deemed necessary for privacy or security." | SHOULD NOT | Not applicable | Proxy or intermediary only. |

### §7.8 Upgrade

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A client MAY send a list of protocol names in the Upgrade header field of a request to invite the server to switch to one or more of the named protocols, in order of descending preference, before sending the final response." | MAY | Not applicable | Upgrading a connection away from HTTP is outside the charter (N7). |
| "A server MAY ignore a received Upgrade header field if it wishes to continue using the current protocol on that connection." | MAY | Not applicable | Server-only. |
| `Upgrade = #protocol` | ABNF | Not applicable | Upgrading a connection away from HTTP is outside the charter (N7). |
| `protocol = protocol-name ["/" protocol-version]` | ABNF | Not applicable | Upgrading a connection away from HTTP is outside the charter (N7). |
| `protocol-name = token` | ABNF | Not applicable | Upgrading a connection away from HTTP is outside the charter (N7). |
| `protocol-version = token` | ABNF | Not applicable | Upgrading a connection away from HTTP is outside the charter (N7). |
| "Although protocol names are registered with a preferred case, recipients SHOULD use case-insensitive comparison when matching each protocol-name to supported protocols." | SHOULD | Not applicable | Upgrading a connection away from HTTP is outside the charter (N7). |
| "A server that sends a 101 (Switching Protocols) response MUST send an Upgrade header field to indicate the new protocol(s) to which the connection is being switched; if multiple protocol layers are being switched, the sender MUST list the protocols in layer-ascending order." | MUST | Not applicable | Server-only. |
| "A server MUST NOT switch to a protocol that was not indicated by the client in the corresponding request's Upgrade header field." | MUST NOT | Not applicable | Server-only. |
| "A server MAY choose to ignore the order of preference indicated by the client and select the new protocol(s) based on other factors, such as the nature of the request or the current load on the server." | MAY | Not applicable | Server-only. |
| "A server that sends a 426 (Upgrade Required) response MUST send an Upgrade header field to indicate the acceptable protocols, in order of descending preference." | MUST | Not applicable | Server-only. |
| "A server MAY send an Upgrade header field in any other response to advertise that it implements support for upgrading to the listed protocols, in order of descending preference, when appropriate for a future request." | MAY | Not applicable | Server-only. |
| "A server MUST NOT switch protocols unless the received message semantics can be honored by the new protocol; an OPTIONS request can be honored by any protocol." | MUST NOT | Not applicable | Server-only. |
| "A sender of Upgrade MUST also send an "Upgrade" connection option in the Connection header field (Section 7.6.1) to inform intermediaries not to forward this field." | MUST | Not applicable | Upgrading a connection away from HTTP is outside the charter (N7). |
| "A server that receives an Upgrade header field in an HTTP/1.0 request MUST ignore that Upgrade field." | MUST | Not applicable | Server-only. |
| "If a server receives both an Upgrade and an Expect header field with the "100-continue" expectation (Section 10.1.1), the server MUST send a 100 (Continue) response before sending a 101 (Switching Protocols) response." | MUST | Not applicable | Server-only. |

### §8.3 Content-Type

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Content-Type = media-type` | ABNF | Implemented | ``MediaType``. `MediaTypeTests.swift`: "application/json; charset=utf-8 parses to its type, subtype and a charset parameter"; `MediaTypeTests.swift`: "A Content-Type field sent twice throws MalformedMediaType rather than picking one, per RFC 9110 §8.3" |
| "A sender that generates a message containing content SHOULD generate a Content-Type header field in that message unless the intended media type of the enclosed representation is unknown to the sender." | SHOULD | Implemented | The client sends the bytes it is given, whose media type it doesn't know, with no Content-Type; RESTServiceContent's encoders send theirs. `EncodedBodyTests.swift`: "A Data body passed without an encoder is sent as it is, with no Content-Type set"; `EncodedBodyTests.swift`: "post encodes the body with JSONEncoder and sends Content-Type: application/json" |
| "If a Content-Type header field is not present, the recipient MAY either assume a media type of "application/octet-stream" ([RFC2046], Section 4.5.1) or examine the data to determine its type." | MAY | Implemented | RESTServiceContent reads a response without Content-Type as `application/octet-stream` and never examines the data. ``MediaType/applicationOctetStream``. `DecodeTests.swift`: "A response without a Content-Type is read as application/octet-stream, never sniffed" |

### §8.3.1 Media Type

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `media-type = type "/" subtype parameters` | ABNF | Implemented | ``MediaType``. `MediaTypeTests.swift`: "application/json; charset=utf-8 parses to its type, subtype and a charset parameter"; `MediaTypeTests.swift`: "A value without a subtype throws MalformedMediaType" |
| `type = token` | ABNF | Implemented | ``MediaType``. `MediaTypeTests.swift`: "application/json; charset=utf-8 parses to its type, subtype and a charset parameter"; `MediaTypeTests.swift`: "A value without a subtype throws MalformedMediaType" |
| `subtype = token` | ABNF | Implemented | ``MediaType``. `MediaTypeTests.swift`: "application/json; charset=utf-8 parses to its type, subtype and a charset parameter"; `MediaTypeTests.swift`: "A value without a subtype throws MalformedMediaType" |
| "The type/subtype MAY be followed by semicolon-delimited parameters (Section 5.6.6) in the form of name/value pairs." | MAY | Implemented | ``MediaType/parameters``. `MediaTypeTests.swift`: "application/json; charset=utf-8 parses to its type, subtype and a charset parameter" |

### §8.3.3 Multipart Types

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The message body is itself a protocol element; a sender MUST generate only CRLF to represent line breaks between body parts." | MUST | Not applicable | The client generates no multipart body; a body is the caller's bytes, and encoding is RESTServiceContent's (D7). |

### §8.4 Content-Encoding

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Content-Encoding = #content-coding` | ABNF | Missing | No typed value. REST-94 |
| "If one or more encodings have been applied to a representation, the sender that applied the encodings MUST generate a Content-Encoding header field that lists the content codings in the order in which they were applied." | MUST | Not applicable | The client applies no content coding to what it sends; a body is the caller's bytes (D7). |
| "Note that the coding named "identity" is reserved for its special role in Accept-Encoding and thus SHOULD NOT be included." | SHOULD NOT | Not applicable | The client applies no content coding to what it sends; a body is the caller's bytes (D7). |
| "An origin server MAY respond with a status code of 415 (Unsupported Media Type) if a representation in the request message has a content coding that is not acceptable." | MAY | Not applicable | Origin server only. |

### §8.4.1 Content Codings

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `content-coding = token` | ABNF | Missing | No typed value. REST-94 |

### §8.4.1.1 Compress Coding

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A recipient SHOULD consider "x-compress" to be equivalent to "compress"." | SHOULD | Missing | No typed `Content-Encoding` value reads content codings. REST-94 |

### §8.4.1.3 Gzip Coding

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A recipient SHOULD consider "x-gzip" to be equivalent to "gzip"." | SHOULD | Missing | No typed `Content-Encoding` value reads content codings. REST-94 |

### §8.5 Content-Language

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Content-Language = #language-tag` | ABNF | Missing | No typed value. REST-94 |
| "Multiple languages MAY be listed for content that is intended for multiple audiences." | MAY | Missing | No typed `Content-Language` value. REST-94 |
| "Content-Language MAY be applied to any media type -- it is not limited to textual documents." | MAY | Missing | No typed `Content-Language` value. REST-94 |

### §8.5.1 Language Tags

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `language-tag = <Language-Tag, see [RFC5646], Section 2.1>` | ABNF | Missing | No typed value. REST-94 |

### §8.6 Content-Length

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Content-Length = 1*DIGIT` | ABNF | Implemented | `Sources/RESTService/Transport/HTTPResponse+BodyLength.swift` reads each element as ASCII digits only, with no sign or whitespace inside, and leading zeros read as the number they pad. `HTTPResponse+BodyLengthTests.swift`: "A Content-Length that isn't only ASCII digits announces no length", "Leading zeros pad the number they precede, as 1*DIGIT allows: 042 announces 42"; `HTTPResponse+BodyLengthPropertyTests.swift`: "Any non-negative Int64 in decimal, repeated 1 to 3 times across field lines and comma-separated lists, announces itself" |
| "A user agent SHOULD send Content-Length in a request when the method defines a meaning for enclosed content and it is not sending Transfer-Encoding." | SHOULD | Implemented | The transports send a body's known length as Content-Length: AsyncHTTPClient from the length the client hands it, URLSession on its own. The test pins the AsyncHTTPClient transport. `AsyncHTTPClientTransportStreamingTests.swift`: "A request body of known length reaches the server whole, with that Content-Length" |
| "A user agent SHOULD NOT send a Content-Length header field when the request message does not contain content and the method semantics do not anticipate such data." | SHOULD NOT | Implemented | The client hands a transport an empty body as no content, which it sends with no Content-Length. The test pins the AsyncHTTPClient transport. `AsyncHTTPClientTransportContractTests.swift`: "A nil body and an empty one are sent alike, as no content" |
| "A server MAY send a Content-Length header field in a response to a HEAD request (Section 9.3.2); a server MUST NOT send Content-Length in such a response unless its field value equals the decimal number of octets that would have been sent in the content of a response if the same request had used the GET method." | MUST NOT, MAY | Not applicable | Server-only. |
| "A server MAY send a Content-Length header field in a 304 (Not Modified) response to a conditional GET request (Section 15.4.5); a server MUST NOT send Content-Length in such a response unless its field value equals the decimal number of octets that would have been sent in the content of a 200 (OK) response to the same request." | MUST NOT, MAY | Not applicable | Server-only. |
| "A server MUST NOT send a Content-Length header field in any response with a status code of 1xx (Informational) or 204 (No Content)." | MUST NOT | Not applicable | Server-only. |
| "A server MUST NOT send a Content-Length header field in any 2xx (Successful) response to a CONNECT request (Section 9.3.6)." | MUST NOT | Not applicable | Server-only. |
| "Aside from the cases defined above, in the absence of Transfer-Encoding, an origin server SHOULD send a Content-Length header field when the content size is known prior to sending the complete header section." | SHOULD | Not applicable | Origin server only. |
| "Since there is no predefined limit to the length of content, a recipient MUST anticipate potentially large decimal numerals and prevent parsing errors due to integer conversion overflows or precision loss due to integer conversion (Section 17.5)." | MUST | Implemented | `Sources/RESTService/Transport/HTTPResponse+BodyLength.swift` reads the digits of any length and converts them with `Int64(_:)`, which gives `nil` rather than overflowing, so a value past `Int64.max` announces no length. `HTTPResponse+BodyLengthTests.swift`: "A Content-Length of Int64.max announces that length", "A Content-Length past Int64.max announces no length rather than overflowing" |
| "As a result, a sender MUST NOT forward a message with a Content-Length header field value that is known to be incorrect." | MUST NOT | Not applicable | Proxy or intermediary only. |
| "Likewise, a sender MUST NOT forward a message with a Content-Length header field value that does not match the ABNF above, with one exception: a recipient of a Content-Length header field value consisting of the same decimal value repeated as a comma-separated list (e.g, "Content-Length: 42, 42") MAY either reject the message as invalid or replace that invalid field value with a single instance of the decimal value, since this likely indicates that a duplicate was generated or combined by an upstream message processor." | MUST NOT, MAY | Implemented | The client forwards nothing. AsyncHTTPClient's HTTP/1.1 parser takes the MAY's first option and rejects the message; a response that reaches the client with the value repeated gets the second: `Sources/RESTService/Transport/HTTPResponse+BodyLength.swift` reads each field line as a comma-separated list, and the same value repeated across lists and lines as one length; differing values give no length. `HTTPResponse+BodyLengthTests.swift`: "42 sent as two field lines announces 42", "The same value repeated as a comma-separated list on one line announces it, with any optional whitespace and empty elements", "Differing values on two field lines announce no length", "A list holding differing values, or a value that isn't digits, announces no length"; `AsyncHTTPClientTransportMessageFramingTests.swift`: "A Content-Length of the same value repeated, as a list or as two lines, is rejected and its connection closed: the caller gets TransportFailure.other, as RFC 9110 §8.6 permits (RFC 9112 §6.3)" |

### §8.7 Content-Location

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Content-Location = absolute-URI / partial-URI` | ABNF | Missing | No typed value. REST-94 |
| "If Content-Location is included in a 2xx (Successful) response message and its value refers (after conversion to absolute form) to a URI that is the same as the target URI, then the recipient MAY consider the content to be a current representation of that resource at the time indicated by the message origination date." | MAY | Missing | No typed `Content-Location` value. REST-94 |
| "An origin server that receives a Content-Location field in a request message MUST treat the information as transitory request context rather than as metadata to be saved verbatim as part of the representation." | MUST | Not applicable | Origin server only. |
| "An origin server MAY use that context to guide in processing the request or to save it for other uses, such as within source links or versioning metadata." | MAY | Not applicable | Origin server only. |
| "However, an origin server MUST NOT use such context information to alter the request semantics." | MUST NOT | Not applicable | Origin server only. |

### §8.8.1 Weak versus Strong

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "An origin server SHOULD change a weak entity tag whenever it considers prior representations to be unacceptable as a substitute for the current representation." | SHOULD | Not applicable | Origin server only. |

### §8.8.2 Last-Modified

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Last-Modified = HTTP-date` | ABNF | Implemented | ``LastModified``. `HTTPDateFieldTests.swift`: "Each of the three HTTP-date forms parses to the same instant" |

### §8.8.2.1 Generation

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "An origin server SHOULD send Last-Modified for any selected representation for which a last modification date can be reasonably and consistently determined, since its use in conditional requests and evaluating cache freshness ([CACHING]) can substantially reduce unnecessary transfers and significantly improve service availability and scalability." | SHOULD | Not applicable | Origin server only. |
| "An origin server SHOULD obtain the Last-Modified value of the representation as close as possible to the time that it generates the Date field value for its response." | SHOULD | Not applicable | Origin server only. |
| "An origin server with a clock (as defined in Section 5.6.7) MUST NOT generate a Last-Modified date that is later than the server's time of message origination (Date, Section 6.6.1)." | MUST NOT | Not applicable | Origin server only. |
| "If the last modification time is derived from implementation-specific metadata that evaluates to some time in the future, according to the origin server's clock, then the origin server MUST replace that value with the message origination date." | MUST | Not applicable | Origin server only. |
| "An origin server without a clock MUST NOT generate a Last-Modified date for a response unless that date value was assigned to the resource by some other system (presumably one with a clock)." | MUST NOT | Not applicable | Origin server only. |

### §8.8.3 ETag

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `ETag = entity-tag` | ABNF | Implemented | ``EntityTag``. `EntityTagTests.swift`: "A tag is read from a response's ETag field" |
| `entity-tag = [ weak ] opaque-tag` | ABNF | Implemented | ``EntityTag``. `EntityTagTests.swift`: "W/"abc" is a weak tag of abc"; `EntityTagTests.swift`: ""abc" is a strong tag of abc"; `EntityTagTests.swift`: "A value that isn't one entity tag throws MalformedEntityTag" |
| `weak = %s"W/"` | ABNF | Implemented | ``EntityTag/isWeak``. `EntityTagTests.swift`: "W/"abc" is a weak tag of abc"; `EntityTagTests.swift`: "A value that isn't one entity tag throws MalformedEntityTag" |
| `opaque-tag = DQUOTE *etagc DQUOTE` | ABNF | Implemented | ``EntityTag/opaqueTag``. `EntityTagTests.swift`: "A value that isn't one entity tag throws MalformedEntityTag"; `EntityTagTests.swift`: "An opaque tag holding a quote, a space or another control character throws MalformedEntityTag" |
| `etagc = %x21 / %x23-7E / obs-text` | ABNF | Implemented | ``EntityTag/opaqueTag``. `EntityTagTests.swift`: "Every etagc may appear in a tag: !, # through ~, and characters beyond ASCII"; `EntityTagTests.swift`: "An opaque tag holding a quote, a space or another control character throws MalformedEntityTag" |
| "If an origin server provides an entity tag for a representation and the generation of that entity tag does not satisfy all of the characteristics of a strong validator (Section 8.8.1), then the origin server MUST mark the entity tag as weak by prefixing its opaque value with "W/" (case-sensitive)." | MUST | Not applicable | Origin server only. |
| "A sender MAY send the ETag field in a trailer section (see Section 6.5)." | MAY | Not applicable | Server-only; ETag describes the representation a response selects. |

### §8.8.3.1 Generation

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "An origin server SHOULD send an ETag for any selected representation for which detection of changes can be reasonably and consistently determined, since the entity tag's use in conditional requests and evaluating cache freshness ([CACHING]) can substantially reduce unnecessary transfers and significantly improve service availability, scalability, and reliability." | SHOULD | Not applicable | Origin server only. |

### §10.1.1 Expect

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Expect = #expectation` | ABNF | Not applicable | The 100-continue handshake is the transport's stack (N3). |
| `expectation = token [ "=" ( token / quoted-string ) parameters ]` | ABNF | Not applicable | The 100-continue handshake is the transport's stack (N3). |
| "A server that receives an Expect field value containing a member other than 100-continue MAY respond with a 417 (Expectation Failed) status code to indicate that the unexpected expectation cannot be met." | MAY | Not applicable | Server-only. |
| "A client MUST NOT generate a 100-continue expectation in a request that does not include content." | MUST NOT | Not applicable | The 100-continue handshake is the transport's stack, and the client sends no Expect of its own (N3). |
| "A client that will wait for a 100 (Continue) response before sending the request content MUST send an Expect header field containing a 100-continue expectation." | MUST | Not applicable | The 100-continue handshake is the transport's stack, and the client sends no Expect of its own (N3). |
| "A client that sends a 100-continue expectation is not required to wait for any specific length of time; such a client MAY proceed to send the content even if it has not yet received a response." | MAY | Not applicable | The 100-continue handshake is the transport's stack, and the client sends no Expect of its own (N3). |
| "Furthermore, since 100 (Continue) responses cannot be sent through an HTTP/1.0 intermediary, such a client SHOULD NOT wait for an indefinite period before sending the content." | SHOULD NOT | Not applicable | The 100-continue handshake is the transport's stack, and the client sends no Expect of its own (N3). |
| "A client that receives a 417 (Expectation Failed) status code in response to a request containing a 100-continue expectation SHOULD repeat that request without a 100-continue expectation, since the 417 response merely indicates that the response chain does not support expectations (e.g., it passes through an HTTP/1.0 server)." | SHOULD | Not applicable | The 100-continue handshake is the transport's stack, and the client sends no Expect of its own (N3). |
| "A server that receives a 100-continue expectation in an HTTP/1.0 request MUST ignore that expectation." | MUST | Not applicable | Server-only. |
| "A server MAY omit sending a 100 (Continue) response if it has already received some or all of the content for the corresponding request, or if the framing indicates that there is no content." | MAY | Not applicable | Server-only. |
| "A server that sends a 100 (Continue) response MUST ultimately send a final status code, once it receives and processes the request content, unless the connection is closed prematurely." | MUST | Not applicable | Server-only. |
| "A server that responds with a final status code before reading the entire request content SHOULD indicate whether it intends to close the connection (e.g., see Section 9.6 of [HTTP/1.1]) or continue reading the request content." | SHOULD | Not applicable | Server-only. |
| "Upon receiving an HTTP/1.1 (or later) request that has a method, target URI, and complete header section that contains a 100-continue expectation and an indication that request content will follow, an origin server MUST send either:" | MUST | Not applicable | Server-only. |
| "The origin server MUST NOT wait for the content before sending the 100 (Continue) response." | MUST NOT | Not applicable | Server-only. |
| "Upon receiving an HTTP/1.1 (or later) request that has a method, target URI, and complete header section that contains a 100-continue expectation and indicates a request content will follow, a proxy MUST either:" | MUST | Not applicable | Proxy or intermediary only. |
| "If the proxy believes (from configuration or past interaction) that the next inbound server only supports HTTP/1.0, the proxy MAY generate an immediate 100 (Continue) response to encourage the client to begin sending the content." | MAY | Not applicable | Proxy or intermediary only. |

### §10.1.2 From

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `From = mailbox` | ABNF | Missing | No typed value. REST-97 |
| `mailbox = <mailbox, see [RFC5322], Section 3.4>` | ABNF | Missing | No typed value. REST-97 |
| "A user agent SHOULD NOT send a From header field without explicit configuration by the user, since that might conflict with the user's privacy interests or their site's security policy." | SHOULD NOT | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "A robotic user agent SHOULD send a valid From header field so that the person responsible for running the robot can be contacted if problems occur on servers, such as if the robot is sending excessive, unwanted, or invalid requests." | SHOULD | Not applicable | Whether a client is a robot is for the service built on RESTService to decide and configure (N1). |
| "A server SHOULD NOT use the From header field for access control or authentication, since its value is expected to be visible to anyone receiving or observing the request and is often recorded within logfiles and error reports without any expectation of privacy." | SHOULD NOT | Not applicable | Server-only. |

### §10.1.3 Referer

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A user agent MUST NOT include the fragment and userinfo components of the URI reference [URI], if any, when generating the Referer field value." | MUST NOT | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| `Referer = absolute-URI / partial-URI` | ABNF | Missing | No typed value. REST-97 |
| "If the target URI was obtained from a source that does not have its own URI (e.g., input from the user keyboard, or an entry within the user's bookmarks/favorites), the user agent MUST either exclude the Referer header field or send it with a value of "about:blank"." | MUST | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "The Referer header field value need not convey the full URI of the referring resource; a user agent MAY truncate parts other than the referring origin." | MAY | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "A user agent SHOULD NOT send a Referer header field if the referring resource was accessed with a secure protocol and the request target has an origin differing from that of the referring resource, unless the referring resource explicitly allows Referer to be sent." | SHOULD NOT | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "A user agent MUST NOT send a Referer header field in an unsecured HTTP request if the referring resource was accessed with a secure protocol." | MUST NOT | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "An intermediary SHOULD NOT modify or delete the Referer header field when the field value shares the same scheme and host as the target URI." | SHOULD NOT | Not applicable | Proxy or intermediary only. |

### §10.1.4 TE

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `TE = #t-codings` | ABNF | Not applicable | Transfer codings are the transport's stack (N3). |
| `t-codings = "trailers" / ( transfer-coding [ weight ] )` | ABNF | Not applicable | Transfer codings are the transport's stack (N3). |
| `transfer-coding = token *( OWS ";" OWS transfer-parameter )` | ABNF | Not applicable | Transfer codings are the transport's stack (N3). |
| `transfer-parameter = token BWS "=" BWS ( token / quoted-string )` | ABNF | Not applicable | Transfer codings are the transport's stack (N3). |
| "A sender of TE MUST also send a "TE" connection option within the Connection header field (Section 7.6.1) to inform intermediaries not to forward this field." | MUST | Not applicable | TE and connection options are the transport's stack (N3). |

### §10.1.5 User-Agent

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A user agent SHOULD send a User-Agent header field in each request unless specifically configured not to do so." | SHOULD | Missing | The URLSession transport sends URLSession's User-Agent, but the AsyncHTTPClient transport sends none, and nothing tests either. REST-98 |
| `User-Agent = product *( RWS ( product / comment ) )` | ABNF | Missing | No typed value. REST-97 |
| `product = token ["/" product-version]` | ABNF | Missing | No typed value. REST-97 |
| `product-version = token` | ABNF | Missing | No typed value. REST-97 |
| "A sender SHOULD limit generated product identifiers to what is necessary to identify the product; a sender MUST NOT generate advertising or other nonessential information within the product identifier." | MUST NOT, SHOULD | Not applicable | The client generates no User-Agent value of its own; URLSession's is its stack's (N3). A default added for REST-98 must follow it. |
| "A sender SHOULD NOT generate information in product-version that is not a version identifier (i.e., successive versions of the same product name ought to differ only in the product-version portion of the product identifier)." | SHOULD NOT | Not applicable | The client generates no User-Agent value of its own; URLSession's is its stack's (N3). A default added for REST-98 must follow it. |
| "A user agent SHOULD NOT generate a User-Agent header field containing needlessly fine-grained detail and SHOULD limit the addition of subproducts by third parties." | SHOULD NOT, SHOULD | Not applicable | The client generates no User-Agent value of its own; URLSession's is its stack's (N3). A default added for REST-98 must follow it. |

### §10.2.1 Allow

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Allow = #method` | ABNF | Implemented | ``Allow``. `AllowTests.swift`: "RFC 9110 §10.2.1's example parses in order"; `AllowTests.swift`: "A value with no methods is the empty list (RFC 9110 §10.2.1)"; `AllowTests.swift`: "Methods compare case-sensitively: get is not GET (RFC 9110 §9.1)"; `AllowTests.swift`: "An element that is not a token, or two methods with no comma between them, throws MalformedAllow"; `AllowTests.swift`: "A 405's Allow parses into its methods, read from the thrown HTTPClientError" |
| "An origin server MUST generate an Allow header field in a 405 (Method Not Allowed) response and MAY do so in any other response." | MUST, MAY | Not applicable | Origin server only. |
| "A proxy MUST NOT modify the Allow header field -- it does not need to understand all of the indicated methods in order to handle them according to the generic message handling rules." | MUST NOT | Not applicable | Proxy or intermediary only. |

### §10.2.2 Location

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Location = URI-reference` | ABNF | Implemented | ``Location``. `LocationTests.swift`: "A 3xx's Location resolves against the request's URL, each form of reference as RFC 3986 §5.2 says"; `LocationTests.swift`: "Spaces and tabs around the value are ignored, and the reference is kept without them" |
| "If the Location value provided in a 3xx (Redirection) response does not have a fragment component, a user agent MUST process the redirection as if the value inherits the fragment component of the URI reference used to generate the target URI (i.e., the redirection inherits the original reference's fragment, if any)." | MUST | Implemented | ``Location/redirectURL(inheritingFragmentOf:)``. `LocationTests.swift`: "A redirect without a fragment inherits the original reference's, as RFC 9110 §10.2.2's example has it" |

### §10.2.3 Retry-After

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Retry-After = HTTP-date / delay-seconds` | ABNF | Implemented | ``RetryAfter``. `RetryAfterTests.swift`: "120 parses as 120 delay-seconds"; `RetryAfterTests.swift`: "Wed, 21 Oct 2015 07:28:00 GMT parses as that date in each of the three forms" |
| `delay-seconds = 1*DIGIT` | ABNF | Implemented | ``RetryAfter/delaySeconds(_:)``, through `HeaderFields/Parsing/DeltaSeconds.swift`. `RetryAfterTests.swift`: "Delay-seconds spans 0 through 2^31, leading zeros allowed"; `RetryAfterTests.swift`: "Delay-seconds past 2^31 reads as 2^31, as RFC 9111 §1.2.2 reads delta-seconds too large to represent" |

### §10.2.4 Server

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "An origin server MAY generate a Server header field in its responses." | MAY | Not applicable | Origin server only. |
| `Server = product *( RWS ( product / comment ) )` | ABNF | Missing | No typed value. REST-97 |
| "An origin server SHOULD NOT generate a Server header field containing needlessly fine-grained detail and SHOULD limit the addition of subproducts by third parties." | SHOULD NOT, SHOULD | Not applicable | Origin server only. |

### §11.1 Authentication Scheme

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `auth-scheme = token` | ABNF | Implemented | ``Challenge/scheme``, ``Credentials/scheme``. `AuthorizationTests.swift`: "A scheme that is not a token throws MalformedAuthentication"; `WWWAuthenticateTests.swift`: "Schemes and parameter names read in any case, and compare case-insensitively" |

### §11.2 Authentication Parameters

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `token68 = 1*( ALPHA / DIGIT / "-" / "." / "_" / "~" / "+" / "/" ) *"="` | ABNF | Implemented | `HeaderFields/Parsing/Token68.swift`. `AuthorizationTests.swift`: "A token68 parses whole, = padding included"; `AuthorizationTests.swift`: "A token that is not a b64token throws MalformedAuthentication" |
| "Authentication parameters are name/value pairs, where the name token is matched case-insensitively and each parameter name MUST only occur once per challenge." | MUST | Implemented | A challenge, credentials or an `Authentication-Info` or `Proxy-Authentication-Info` value naming a parameter twice, in any case, throws ``MalformedAuthentication``. `WWWAuthenticateTests.swift`: "A parameter given twice in one challenge throws, in any case"; `AuthenticationInfoTests.swift`: "A parameter given twice throws MalformedAuthentication, its names compared case-insensitively" |
| `auth-param = token BWS "=" BWS ( token / quoted-string )` | ABNF | Implemented | ``AuthenticationParameter``. `AuthorizationTests.swift`: "Parameters parse in order, in either form, with BWS around = and empty elements skipped" |

### §11.3 Challenge and Response

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `challenge = auth-scheme [ 1*SP ( token68 / #auth-param ) ]` | ABNF | Implemented | ``Challenge``. `WWWAuthenticateTests.swift`: "RFC 9110 §11.6.1's example is two challenges, the second with three parameters"; `WWWAuthenticateTests.swift`: "A token68 challenge keeps its = padding, and the next element starts a challenge" |

### §11.4 Credentials

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `credentials = auth-scheme [ 1*SP ( token68 / #auth-param ) ]` | ABNF | Implemented | ``Credentials``. `AuthorizationTests.swift`: "A scheme alone parses to credentials with nothing after it"; `AuthorizationTests.swift`: "A value that breaks the credentials grammar throws MalformedAuthentication" |
| "Upon receipt of a request for a protected resource that omits credentials, contains invalid credentials (e.g., a bad password) or partial credentials (e.g., when the authentication scheme requires more than one round trip), an origin server SHOULD send a 401 (Unauthorized) response that contains a WWW-Authenticate header field with at least one (possibly new) challenge applicable to the requested resource." | SHOULD | Not applicable | Origin server only. |
| "Likewise, upon receipt of a request that omits proxy credentials or contains invalid or partial proxy credentials, a proxy that requires authentication SHOULD generate a 407 (Proxy Authentication Required) response that contains a Proxy-Authenticate header field with at least one (possibly new) challenge applicable to the proxy." | SHOULD | Not applicable | Proxy or intermediary only. |

### §11.5 Establishing a Protection Space (Realm)

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If a prior request has been authorized, the user agent MAY reuse the same credentials for all other requests within that protection space for a period of time determined by the authentication scheme, parameters, and/or user preferences (such as a configurable inactivity timeout)." | MAY | Implemented | Configured header fields, an `Authorization` among them, go to every request for the base URL's origin. ``RESTServiceConfiguration/headerFields``. `RESTServiceConfigurationTests.swift`: "An absolute URL to the base URL's origin, its default port written out and its host in capitals, gets the configured header fields" |
| "For historical reasons, a sender MUST only generate the quoted-string syntax." | MUST | Implemented | A `realm` is always serialized as a quoted-string. ``AuthenticationParameter``. `AuthorizationTests.swift`: "Parameters serialize as tokens when they are, quoted otherwise, and a realm always quoted" |

### §11.6.1 WWW-Authenticate

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `WWW-Authenticate = #challenge` | ABNF | Implemented | ``WWWAuthenticate``. `WWWAuthenticateTests.swift`: "A 401's WWW-Authenticate with two challenges parses into both, read from the thrown HTTPClientError"; `WWWAuthenticateTests.swift`: "RFC 9110 §11.6.1's example is two challenges, the second with three parameters" |
| "A server generating a 401 (Unauthorized) response MUST send a WWW-Authenticate header field containing at least one challenge." | MUST | Not applicable | Server-only. |
| "A server MAY generate a WWW-Authenticate header field in other response messages to indicate that supplying credentials (or different credentials) might affect the response." | MAY | Not applicable | Server-only. |
| "A proxy forwarding a response MUST NOT modify any WWW-Authenticate header fields in that response." | MUST NOT | Not applicable | Proxy or intermediary only. |

### §11.6.2 Authorization

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Authorization = credentials` | ABNF | Implemented | ``Authorization``. `AuthorizationTests.swift`: "A request modifier setting Bearer credentials sends exactly Authorization: Bearer <token>" |
| "A proxy forwarding a request MUST NOT modify any Authorization header fields in that request." | MUST NOT | Not applicable | Proxy or intermediary only. |

### §11.6.3 Authentication-Info

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Authentication-Info = #auth-param` | ABNF | Implemented | ``AuthenticationInfo``, its parameters named once each. `AuthenticationInfoTests.swift`: "A 200's Authentication-Info parses into its parameters, read from the response"; `AuthenticationInfoTests.swift`: "A parameter given twice throws MalformedAuthentication, its names compared case-insensitively"; `AuthenticationPropertyTests.swift`: "A parameter list spelled in any case, either value form, BWS around =, and any OWS and empty elements parses to its model" |

### §11.7.1 Proxy-Authenticate

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A proxy MUST send at least one Proxy-Authenticate header field in each 407 (Proxy Authentication Required) response that it generates." | MUST | Not applicable | Proxy or intermediary only. |
| `Proxy-Authenticate = #challenge` | ABNF | Implemented | ``ProxyAuthenticate``. `WWWAuthenticateTests.swift`: "A 407's Proxy-Authenticate parses into its challenges, read from the thrown HTTPClientError" |

### §11.7.2 Proxy-Authorization

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Proxy-Authorization = credentials` | ABNF | Implemented | ``ProxyAuthorization``. `AuthorizationTests.swift`: "Proxy-Authorization is sent under its own name, in the same form"; `AuthorizationTests.swift`: "Proxy-Authorization reads the credentials Authorization does" |
| "A proxy MAY relay the credentials from the client request to the next proxy if that is the mechanism by which the proxies cooperatively authenticate a given request." | MAY | Not applicable | Proxy or intermediary only. |

### §11.7.3 Proxy-Authentication-Info

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Proxy-Authentication-Info = #auth-param` | ABNF | Implemented | ``ProxyAuthenticationInfo``. `AuthenticationInfoTests.swift`: "A Proxy-Authentication-Info parses into its parameters, read from the response"; `AuthenticationInfoTests.swift`: "A value that breaks the #auth-param grammar throws MalformedAuthentication"; `AuthenticationPropertyTests.swift`: "Any list of parameters serializes as Authentication-Info and Proxy-Authentication-Info and parses back to the same parameters" |

### §12.1 Proactive Negotiation

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "In order to improve the server's guess, a user agent MAY send request header fields that describe its preferences." | MAY | Implemented | A caller sends Accept and the other preference fields as configured header fields or from a request modifier. `RESTServiceConfigurationTests.swift`: "The configured header fields are sent with a request" |

### §12.4.2 Quality Values

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `weight = OWS ";" OWS "q=" qvalue` | ABNF | Missing | No typed value. REST-93 |
| `qvalue = ( "0" [ "." 0*3DIGIT ] ) / ( "1" [ "." 0*3("0") ] )` | ABNF | Missing | No typed value. REST-93 |
| "A sender of qvalue MUST NOT generate more than three digits after the decimal point." | MUST NOT | Missing | No typed qvalue is generated. REST-93 |

### §12.5.1 Accept

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Accept = #( media-range [ weight ] )` | ABNF | Missing | No typed value. REST-93 |
| `media-range = ( "*/*" / ( type "/" "*" ) / ( type "/" subtype ) ) parameters` | ABNF | Missing | No typed value. REST-93 |
| "Senders using weights SHOULD send "q" last (after all media-range parameters)." | SHOULD | Missing | No typed Accept value is generated. REST-93 |
| "Recipients SHOULD process any parameter named "q" as weight, regardless of parameter ordering." | SHOULD | Not applicable | Origin server only. |

### §12.5.2 Accept-Charset

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Accept-Charset = #( ( token / "*" ) [ weight ] )` | ABNF | Missing | No typed value. REST-93 |
| "A user agent MAY associate a quality value with each charset to indicate the user's relative preference for that charset, as defined in Section 12.4.2." | MAY | Missing | No typed Accept-Charset value. REST-93 |

### §12.5.3 Accept-Encoding

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Accept-Encoding = #( codings [ weight ] )` | ABNF | Missing | No typed value. REST-93 |
| `codings = content-coding / "identity" / "*"` | ABNF | Missing | No typed value. REST-93 |
| "Each codings value MAY be given an associated quality value (weight) representing the preference for that encoding, as defined in Section 12.4.2." | MAY | Missing | No typed Accept-Encoding value. REST-93 |
| "If a non-empty Accept-Encoding header field is present in a request and none of the available representations for the response have a content coding that is listed as acceptable, the origin server SHOULD send a response without any content coding unless the identity coding is indicated as unacceptable." | SHOULD | Not applicable | Origin server only. |
| "In order to avoid confusion with issues related to media types, servers that fail a request with a 415 status for reasons unrelated to content codings MUST NOT include the Accept-Encoding header field." | MUST NOT | Not applicable | Server-only. |

### §12.5.4 Accept-Language

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Accept-Language = #( language-range [ weight ] )` | ABNF | Missing | No typed value. REST-93 |
| `language-range = <language-range, see [RFC4647], Section 2.1>` | ABNF | Missing | No typed value. REST-93 |
| "A user agent that does not provide such control to the user MUST NOT send an Accept-Language header field." | MUST NOT | Implemented | The client adds no Accept-Language of its own. URLSession adds one from the system's language settings, which the user controls (N3). ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |

### §12.5.5 Vary

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Vary = #( "*" / field-name )` | ABNF | Not applicable | Vary keys a cache, and caching is left to the transport's cache (D10). |
| "A proxy MUST NOT generate "*" in a Vary field value." | MUST NOT | Not applicable | Proxy or intermediary only. |
| "To inform cache recipients that they MUST NOT use this response to satisfy a later request unless the later request has the same values for the listed header fields as the original request (Section 4.1 of [CACHING]) or reuse of the response has been validated by the origin server." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "An origin server SHOULD generate a Vary header field on a cacheable response when it wishes that response to be selectively reused for subsequent requests." | SHOULD | Not applicable | Origin server only. |

## RFC 9110 §§9 and 13–15

RFC 9110, HTTP Semantics: methods (§9), conditional requests (§13), range requests (§14) and
status codes (§15), with the redirect rules of §15.4.

### §9.1 Overview

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `method = token` | ABNF | Implemented | A method is a swift-http-types `HTTPRequest.Method`, whose initializer takes only a token, and ``Allow`` reads each method as a token, compared case-sensitively. `AllowTests.swift`: "An element that is not a token, or two methods with no comma between them, throws MalformedAllow"; `AllowTests.swift`: "Methods compare case-sensitively: get is not GET (RFC 9110 §9.1)"; `RESTServiceMethodTests.swift`: "An extension method reaches the server unchanged" |
| "All general-purpose servers MUST support the methods GET and HEAD." | MUST | Not applicable | Server-only. |
| "All other methods are OPTIONAL." | OPTIONAL | Not applicable | Server-only. |
| "An origin server that receives a request method that is unrecognized or not implemented SHOULD respond with the 501 (Not Implemented) status code." | SHOULD | Not applicable | Origin server only. |
| "An origin server that receives a request method that is recognized and implemented, but not allowed for the target resource, SHOULD respond with the 405 (Method Not Allowed) status code." | SHOULD | Not applicable | Origin server only. |

### §9.2.1 Safe Methods

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A user agent SHOULD distinguish between safe and unsafe methods when presenting potential actions to a user, such that the user can be made aware of an unsafe action before it is requested." | SHOULD | Not applicable | Presenting actions to a user is the app's; the library has no UI (N4). |
| "If the purpose of such a resource is to perform an unsafe action, then the resource owner MUST disable or disallow that action when it is accessed using a safe request method." | MUST | Not applicable | Origin server only. |

### §9.2.2 Idempotent Methods

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A client SHOULD NOT automatically retry a request with a non-idempotent method unless it has some means to know that the request semantics are actually idempotent, regardless of the method, or some means to detect that the original request was never applied." | SHOULD NOT | Implemented | The client and its transports send each request once per call. The opt-in retry operators repeat a method that isn't idempotent only after a failure showing the request was never sent, or when the caller says the request is safe to repeat. ``Afluent/AsynchronousUnitOfWork/retryTransportFailures(retries:backoff:retryingNonIdempotentMethods:)``, ``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``. `RetryTransportFailuresTests.swift`: "A POST that times out throws transportFailed unretried, as it may have been applied", "A POST whose host can't be found is sent again without opting in, as it never reached the server"; `RespondToRateLimitingTests.swift`: "A request with a method that isn't idempotent throws its 429 or 503 unretried"; `URLSessionTransportContractTests.swift`: "Every request is sent once per call: the transport neither caches an answer nor retries"; `AsyncHTTPClientTransportContractTests.swift`: "Every request is sent once per call: the transport neither caches an answer nor retries" |
| "A proxy MUST NOT automatically retry non-idempotent requests." | MUST NOT | Not applicable | Proxy or intermediary only. |
| "A client SHOULD NOT automatically retry a failed automatic retry." | SHOULD NOT | Implemented | ``Afluent/AsynchronousUnitOfWork/retryTransportFailures(retries:backoff:retryingNonIdempotentMethods:)`` retries once unless the caller asks for more. The retries of ``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)`` answer a server that asked the client to come back, not a failure. `RetryTransportFailuresTests.swift`: "By default the work retries once, so a failed retry is not retried" |

### §9.3.1 GET

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A client SHOULD NOT generate content in a GET request unless it is made directly to an origin server that has previously indicated, in or out of band, that such a request has a purpose and will be adequately supported." | SHOULD NOT | Implemented | ``RESTService/get(_:requestModifier:)`` takes no body; only ``RESTService/request(_:method:body:)`` sends a GET with content, when the caller passes it. `RESTServiceMethodTests.swift`: "get sends a GET with no body" |
| "An origin server SHOULD NOT rely on private agreements to receive content, since participants in HTTP communication are often unaware of intermediaries along the request chain." | SHOULD NOT | Not applicable | Origin server only. |
| "The response to a GET request is cacheable; a cache MAY use it to satisfy subsequent GET and HEAD requests unless otherwise indicated by the Cache-Control header field (Section 5.2 of [CACHING])." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §9.3.2 HEAD

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The HEAD method is identical to GET except that the server MUST NOT send content in the response." | MUST NOT | Not applicable | Server-only. |
| "The server SHOULD send the same header fields in response to a HEAD request as it would have sent if the request method had been GET." | SHOULD | Not applicable | Server-only. |
| "However, a server MAY omit header fields for which a value is determined only while generating the content." | MAY | Not applicable | Server-only. |
| "A client SHOULD NOT generate content in a HEAD request unless it is made directly to an origin server that has previously indicated, in or out of band, that such a request has a purpose and will be adequately supported." | SHOULD NOT | Implemented | ``RESTService/head(_:requestModifier:)`` takes no body; only ``RESTService/request(_:method:body:)`` sends a HEAD with content, when the caller passes it. `RESTServiceMethodTests.swift`: "head sends a HEAD" |
| "An origin server SHOULD NOT rely on private agreements to receive content, since participants in HTTP communication are often unaware of intermediaries along the request chain." | SHOULD NOT | Not applicable | Origin server only. |
| "The response to a HEAD request is cacheable; a cache MAY use it to satisfy subsequent HEAD requests unless otherwise indicated by the Cache-Control header field (Section 5.2 of [CACHING])." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §9.3.3 POST

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If one or more resources has been created on the origin server as a result of successfully processing a POST request, the origin server SHOULD send a 201 (Created) response containing a Location header field that provides an identifier for the primary resource created (Section 10.2.2) and a representation that describes the status of the request while referring to the new resource(s)." | SHOULD | Not applicable | Origin server only. |
| "If the result of processing a POST would be equivalent to a representation of an existing resource, an origin server MAY redirect the user agent to that resource by sending a 303 (See Other) response with the existing resource's identifier in the Location field." | MAY | Not applicable | Origin server only. |

### §9.3.4 PUT

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If the target resource does not have a current representation and the PUT successfully creates one, then the origin server MUST inform the user agent by sending a 201 (Created) response." | MUST | Not applicable | Origin server only. |
| "If the target resource does have a current representation and that representation is successfully modified in accordance with the state of the enclosed representation, then the origin server MUST send either a 200 (OK) or a 204 (No Content) response to indicate successful completion of the request." | MUST | Not applicable | Origin server only. |
| "An origin server SHOULD verify that the PUT representation is consistent with its configured constraints for the target resource." | SHOULD | Not applicable | Origin server only. |
| "When a PUT representation is inconsistent with the target resource, the origin server SHOULD either make them consistent, by transforming the representation or changing the resource configuration, or respond with an appropriate error message containing sufficient information to explain why the representation is unsuitable." | SHOULD | Not applicable | Origin server only. |
| "As a result, an origin server SHOULD ignore unrecognized header and trailer fields received in a PUT request (i.e., not save them as part of the resource state)." | SHOULD | Not applicable | Origin server only. |
| "An origin server MUST NOT send a validator field (Section 8.8), such as an ETag or Last-Modified field, in a successful response to PUT unless the request's representation data was saved without any transformation applied to the content (i.e., the resource's new representation data is identical to the content received in the PUT request) and the validator field value reflects the new representation." | MUST NOT | Not applicable | Origin server only. |
| "A service that selects a proper URI on behalf of the client, after receiving a state-changing request, SHOULD be implemented using the POST method rather than PUT." | SHOULD | Not applicable | Binds the design of a service, not a client. |
| "If the origin server will not make the requested PUT state change to the target resource and instead wishes to have it applied to a different resource, such as when the resource has been moved to a different URI, then the origin server MUST send an appropriate 3xx (Redirection) response; the user agent MAY then make its own decision regarding whether or not to redirect the request." | MUST, MAY | Implemented | The MUST is the origin server's. Whether a redirect is followed is the transport's redirect policy, which the caller configures; one it doesn't follow is the answer. `RESTServiceResponseURLTests.swift`: "When the session's delegate refuses a redirect, the response is that 3xx, its url the URL that answered it, against which its relative Location resolves"; `AsyncHTTPClientTransportContractTests.swift`: "A redirect the client is configured not to follow is the answer, from the URL the request was sent to" |

### §9.3.5 DELETE

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If a DELETE method is successfully applied, the origin server SHOULD send" | SHOULD | Not applicable | Origin server only. |
| "A client SHOULD NOT generate content in a DELETE request unless it is made directly to an origin server that has previously indicated, in or out of band, that such a request has a purpose and will be adequately supported." | SHOULD NOT | Implemented | ``RESTService/delete(_:requestModifier:)`` takes no body; only ``RESTService/request(_:method:body:)`` sends a DELETE with content, when the caller passes it. `RESTServiceMethodTests.swift`: "delete sends a DELETE" |
| "An origin server SHOULD NOT rely on private agreements to receive content, since participants in HTTP communication are often unaware of intermediaries along the request chain." | SHOULD NOT | Not applicable | Origin server only. |

### §9.3.6 CONNECT

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "There is no default port; a client MUST send the port number even if the CONNECT request is based on a URI reference that contains an authority component with an elided port (Section 4.1)." | MUST | Implemented | The client sends no CONNECT: one throws ``RESTServiceError/invalidRequest`` before it reaches the transport. `RESTServiceMethodTests.swift`: "A request with the CONNECT method throws invalidRequest, and nothing is sent"; `RESTServiceTransportTests.swift`: "A CONNECT, and a TRACE with content, throw invalidRequest without reaching the transport" |
| "A server MUST reject a CONNECT request that targets an empty or invalid port number, typically by responding with a 400 (Bad Request) status code." | MUST | Not applicable | Server-only. |
| "An origin server MAY accept a CONNECT request, but most origin servers do not implement CONNECT." | MAY | Not applicable | Origin server only. |
| "A tunnel is closed when a tunnel intermediary detects that either side has closed its connection: the intermediary MUST attempt to send any outstanding data that came from the closed side to the other side, close both connections, and then discard any remaining data left undelivered." | MUST | Not applicable | Proxy or intermediary only. |
| "Proxies that support CONNECT SHOULD restrict its use to a limited set of known ports or a configurable list of safe request targets." | SHOULD | Not applicable | Proxy or intermediary only. |
| "A server MUST NOT send any Transfer-Encoding or Content-Length header fields in a 2xx (Successful) response to CONNECT." | MUST NOT | Not applicable | Server-only. |
| "A client MUST ignore any Content-Length or Transfer-Encoding header fields received in a successful response to CONNECT." | MUST | Not applicable | The client sends no CONNECT (one throws ``RESTServiceError/invalidRequest``), so it receives no response to one. |

### §9.3.7 OPTIONS

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A server generating a successful response to OPTIONS SHOULD send any header that might indicate optional features implemented by the server and applicable to the target resource (e.g., Allow), including potential extensions not defined by this specification." | SHOULD | Not applicable | Server-only. |
| "A client MAY send a Max-Forwards header field in an OPTIONS request to target a specific recipient in the request chain (see Section 7.6.2)." | MAY | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets, so a caller can send one. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "A proxy MUST NOT generate a Max-Forwards header field while forwarding a request unless that request was received with a Max-Forwards field." | MUST NOT | Not applicable | Proxy or intermediary only. |
| "A client that generates an OPTIONS request containing content MUST send a valid Content-Type header field describing the representation media type." | MUST | Implemented | An OPTIONS with content (a non-empty body, a streamed body not known to be empty, or a background upload's file) whose header fields, after the request modifier ran, have no Content-Type that parses as a ``MediaType`` throws ``RESTServiceError/invalidRequest`` and sends nothing; two Content-Type lines throw too, as the field isn't a list (§5.3). `RESTServiceOptionsTests.swift`: "An OPTIONS with content and no Content-Type throws invalidRequest and reaches no transport", "An OPTIONS with content and a Content-Type that isn't a media type throws invalidRequest and reaches no transport", "An OPTIONS with content and two Content-Type lines throws invalidRequest and reaches no transport, as Content-Type isn't a list", "A request with content that the modifier turns into an OPTIONS without a Content-Type throws invalidRequest and reaches no transport", "An OPTIONS with no body, or an empty one, and no Content-Type is sent, as an empty body is no content", "An OPTIONS with content and a Content-Type the modifier sets to a media type is sent with its body", "A streamed OPTIONS whose body isn't known to be empty and that has no Content-Type throws invalidRequest and reaches no transport"; `RESTServiceBackgroundSessionUploadTests.swift`: "A modifier that makes the upload an OPTIONS without a valid Content-Type throws invalidRequest and sends nothing", "A modifier that makes the upload an OPTIONS with a valid Content-Type sends the file" |

### §9.3.8 TRACE

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The final recipient of the request SHOULD reflect the message received, excluding some fields described below, back to the client as the content of a 200 (OK) response." | SHOULD | Not applicable | Server-only. |
| "A client MUST NOT generate fields in a TRACE request containing sensitive data that might be disclosed by the response." | MUST NOT | Implemented | A TRACE gets none of the configured header fields, and the defaults a modifier turning another method into TRACE returns unchanged are removed. ``RESTServiceConfiguration/headerFields``. `RESTServiceTraceTests.swift`: "A TRACE to the base URL's origin carries none of the configured header fields", "A modifier that turns a GET into a TRACE has the configured header fields it was handed removed". Nor does it get the cookies the URLSession transport's session stores for its URL. On Apple platforms a TRACE, its redirects and a background session's TRACE download are sent with `httpShouldHandleCookies` off, so the session adds none (`Sources/RESTServiceURLSession/Transport/_URLSessionTransport.swift`, `RedirectDelegate.swift`); a stubbed session can't see the cookies Apple's HTTP protocol adds, so the tests pin the flag, which a loopback check showed decides them. On Linux, swift-corelibs-foundation 6.4.3 adds them whatever the request says, so a TRACE to a URL the storage holds cookies for throws ``RESTServiceError/invalidRequest`` and sends nothing; a cookie stored between that check and the task's creation would still go. `URLSessionTransportTraceCookieTests.swift`: "A TRACE is sent with cookie handling off, so the cookies the session stores for its URL don't go", "A streamed TRACE is sent with cookie handling off too", "A TRACE's redirect is sent with cookie handling off, even when the session's delegate answers with a request of its own", "On Linux, a TRACE to a URL the session stores cookies for throws invalidRequest and sends nothing", "A TRACE to a URL the session stores no cookie for is sent, with no Cookie", "A request other than a TRACE goes with the cookies the session stores for its URL"; `RESTServiceBackgroundSessionDownloadTests.swift`: "A download goes with the cookies the session stores for its URL, unless it is a TRACE (RFC 9110 §9.3.8)" |
| "The final recipient of the request SHOULD exclude any request fields that are likely to contain sensitive data when that recipient generates the response content." | SHOULD | Not applicable | Server-only. |
| "A client MUST NOT send content in a TRACE request." | MUST NOT | Implemented | A TRACE with a non-empty body throws ``RESTServiceError/invalidRequest`` and sends nothing. `RESTServiceTraceTests.swift`: "A TRACE with a body throws invalidRequest and sends nothing", "A request with a body that the modifier turns into a TRACE throws invalidRequest and sends nothing" |

### §13.1.1 If-Match

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "An origin server MUST use the strong comparison function when comparing entity tags for If-Match (Section 8.8.3.2), since the client intends this precondition to prevent the method from being applied if there have been any changes to the representation data." | MUST | Not applicable | Origin server only. |
| `If-Match = "*" / #entity-tag` | ABNF | Implemented | ``IfMatch``. `IfMatchTests.swift`: "* parses as any, with or without whitespace around it"; `IfMatchTests.swift`: "A list of tags parses in order"; `IfMatchTests.swift`: "A malformed element, a missing comma, or * mixed into a list throws MalformedEntityTag" |
| "When an origin server receives a request that selects a representation and that request includes an If-Match header field, the origin server MUST evaluate the If-Match condition per Section 13.2 prior to performing the method." | MUST | Not applicable | Origin server only. |
| "An origin server that evaluates an If-Match condition MUST NOT perform the requested method if the condition evaluates to false." | MUST NOT | Not applicable | Origin server only. |
| "Instead, the origin server MAY indicate that the conditional request failed by responding with a 412 (Precondition Failed) status code." | MAY | Not applicable | Origin server only. |
| "Alternatively, if the request is a state-changing operation that appears to have already been applied to the selected representation, the origin server MAY respond with a 2xx (Successful) status code (i.e., the change requested by the user agent has already succeeded, but the user agent might not be aware of it, perhaps because the prior response was lost or an equivalent change was made by some other user agent)." | MAY | Not applicable | Origin server only. |
| "A client MAY send an If-Match header field in a GET request to indicate that it would prefer a 412 (Precondition Failed) response if the selected representation does not match." | MAY | Implemented | A request modifier sets ``IfMatch`` on any method, and a 412 throws ``HTTPClientError/preconditionFailed``. `ConditionalRequestTests.swift`: "If-Match * is sent as *"; `ConditionalRequestTests.swift`: "A PUT with If-Match whose tag changed throws preconditionFailed carrying the 412 response" |
| "A cache or intermediary MAY ignore If-Match because its interoperability features are only necessary for an origin server." | MAY | Not applicable | Cache or intermediary only. |

### §13.1.2 If-None-Match

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A recipient MUST use the weak comparison function when comparing entity tags for If-None-Match (Section 8.8.3.2), since weak entity tags can be used for cache validation even if there have been changes to the representation data." | MUST | Not applicable | Binds the server or cache that evaluates the field; the client only sends it. |
| `If-None-Match = "*" / #entity-tag` | ABNF | Implemented | ``IfNoneMatch``. `ConditionalRequestTests.swift`: "A modifier's If-None-Match list is sent, and a 304 comes back as the response"; `EntityTagPropertyTests.swift`: "Any list of tags, spelled with any optional whitespace and empty elements, parses to the same tags" |
| "When a client desires to update one or more stored responses that have entity tags, the client SHOULD generate an If-None-Match header field containing a list of those entity tags when making a GET request; this allows recipient servers to send a 304 (Not Modified) response to indicate when one of those stored responses matches the selected representation." | SHOULD | Not applicable | The client stores no responses; caching is left to the transport's cache (D10). |
| "When an origin server receives a request that selects a representation and that request includes an If-None-Match header field, the origin server MUST evaluate the If-None-Match condition per Section 13.2 prior to performing the method." | MUST | Not applicable | Origin server only. |
| "An origin server that evaluates an If-None-Match condition MUST NOT perform the requested method if the condition evaluates to false; instead, the origin server MUST respond with either a) the 304 (Not Modified) status code if the request method is GET or HEAD or b) the 412 (Precondition Failed) status code for all other request methods." | MUST NOT, MUST | Not applicable | Origin server only. |

### §13.1.3 If-Modified-Since

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `If-Modified-Since = HTTP-date` | ABNF | Implemented | ``IfModifiedSince``. `ConditionalRequestTests.swift`: "A response's Last-Modified is read, and sent back as If-Modified-Since"; `EntityTagPropertyTests.swift`: "Any whole second in the years 0000 through 9999 round-trips through Last-Modified, If-Modified-Since and If-Unmodified-Since" |
| "A recipient MUST ignore If-Modified-Since if the request contains an If-None-Match header field; the condition in If-None-Match is considered to be a more accurate replacement for the condition in If-Modified-Since, and the two are only combined for the sake of interoperating with older intermediaries that might not implement If-None-Match." | MUST | Not applicable | Binds the server or cache that evaluates the field; the client only sends it. |
| "A recipient MUST ignore the If-Modified-Since header field if the received field value is not a valid HTTP-date, the field value has more than one member, or if the request method is neither GET nor HEAD." | MUST | Not applicable | Binds the server or cache that evaluates the field; the client only sends it. |
| "A recipient MUST ignore the If-Modified-Since header field if the resource does not have a modification date available." | MUST | Not applicable | Binds the server or cache that evaluates the field; the client only sends it. |
| "A recipient MUST interpret an If-Modified-Since field value's timestamp in terms of the origin server's clock." | MUST | Not applicable | Binds the server or cache that evaluates the field; the client only sends it. |
| "When an origin server receives a request that selects a representation and that request includes an If-Modified-Since header field without an If-None-Match header field, the origin server SHOULD evaluate the If-Modified-Since condition per Section 13.2 prior to performing the method." | SHOULD | Not applicable | Origin server only. |
| "An origin server that evaluates an If-Modified-Since condition SHOULD NOT perform the requested method if the condition evaluates to false; instead, the origin server SHOULD generate a 304 (Not Modified) response, including only those metadata that are useful for identifying or updating a previously cached response." | SHOULD NOT, SHOULD | Not applicable | Origin server only. |

### §13.1.4 If-Unmodified-Since

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `If-Unmodified-Since = HTTP-date` | ABNF | Implemented | ``IfUnmodifiedSince``. `ConditionalRequestTests.swift`: "A PUT with If-Unmodified-Since sends the date, and a 412 throws preconditionFailed"; `EntityTagPropertyTests.swift`: "Any whole second in the years 0000 through 9999 round-trips through Last-Modified, If-Modified-Since and If-Unmodified-Since" |
| "A recipient MUST ignore If-Unmodified-Since if the request contains an If-Match header field; the condition in If-Match is considered to be a more accurate replacement for the condition in If-Unmodified-Since, and the two are only combined for the sake of interoperating with older intermediaries that might not implement If-Match." | MUST | Not applicable | Binds the server or cache that evaluates the field; the client only sends it. |
| "A recipient MUST ignore the If-Unmodified-Since header field if the received field value is not a valid HTTP-date (including when the field value appears to be a list of dates)." | MUST | Not applicable | Binds the server or cache that evaluates the field; the client only sends it. |
| "A recipient MUST ignore the If-Unmodified-Since header field if the resource does not have a modification date available." | MUST | Not applicable | Binds the server or cache that evaluates the field; the client only sends it. |
| "A recipient MUST interpret an If-Unmodified-Since field value's timestamp in terms of the origin server's clock." | MUST | Not applicable | Binds the server or cache that evaluates the field; the client only sends it. |
| "When an origin server receives a request that selects a representation and that request includes an If-Unmodified-Since header field without an If-Match header field, the origin server MUST evaluate the If-Unmodified-Since condition per Section 13.2 prior to performing the method." | MUST | Not applicable | Origin server only. |
| "An origin server that evaluates an If-Unmodified-Since condition MUST NOT perform the requested method if the condition evaluates to false." | MUST NOT | Not applicable | Origin server only. |
| "Instead, the origin server MAY indicate that the conditional request failed by responding with a 412 (Precondition Failed) status code." | MAY | Not applicable | Origin server only. |
| "Alternatively, if the request is a state-changing operation that appears to have already been applied to the selected representation, the origin server MAY respond with a 2xx (Successful) status code (i.e., the change requested by the user agent has already succeeded, but the user agent might not be aware of it, perhaps because the prior response was lost or an equivalent change was made by some other user agent)." | MAY | Not applicable | Origin server only. |
| "A client MAY send an If-Unmodified-Since header field in a GET request to indicate that it would prefer a 412 (Precondition Failed) response if the selected representation has been modified." | MAY | Implemented | A request modifier sets ``IfUnmodifiedSince`` on any method, and a 412 throws ``HTTPClientError/preconditionFailed``. `ConditionalRequestTests.swift`: "A PUT with If-Unmodified-Since sends the date, and a 412 throws preconditionFailed" |
| "A cache or intermediary MAY ignore If-Unmodified-Since because its interoperability features are only necessary for an origin server." | MAY | Not applicable | Cache or intermediary only. |

### §13.1.5 If-Range

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `If-Range = entity-tag / HTTP-date` | ABNF | Missing | No typed value. REST-106 |
| "A client MUST NOT generate an If-Range header field in a request that does not contain a Range header field." | MUST NOT | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "A server MUST ignore an If-Range header field received in a request that does not contain a Range header field." | MUST | Not applicable | Server-only. |
| "An origin server MUST ignore an If-Range header field received in a request for a target resource that does not support Range requests." | MUST | Not applicable | Origin server only. |
| "A client MUST NOT generate an If-Range header field containing an entity tag that is marked as weak." | MUST NOT | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. A typed If-Range added for REST-106 must refuse a weak tag. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "A client MUST NOT generate an If-Range header field containing an HTTP-date unless the client has no entity tag for the corresponding representation and the date is a strong validator in the sense defined by Section 8.8.2.2." | MUST NOT | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "A server that receives an If-Range header field on a Range request MUST evaluate the condition per Section 13.2 prior to performing the method." | MUST | Not applicable | Server-only. |
| "A recipient of an If-Range header field MUST ignore the Range header field if the If-Range condition evaluates to false." | MUST | Not applicable | Binds the server that evaluates the field; the client only sends it. |
| "Otherwise, the recipient SHOULD process the Range header field as requested." | SHOULD | Not applicable | Binds the server that evaluates the field; the client only sends it. |

### §13.2.1 When to Evaluate

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Except when excluded below, a recipient cache or origin server MUST evaluate received request preconditions after it has successfully performed its normal request checks and just before it would process the request content (if any) or perform the action associated with the request method." | MUST | Not applicable | Cache or origin server only. |
| "A server MUST ignore all received preconditions if its response to the same request without those conditions, prior to processing the request content, would have been a status code other than a 2xx (Successful) or 412 (Precondition Failed)." | MUST | Not applicable | Server-only. |
| "A server that is not the origin server for the target resource and cannot act as a cache for requests on the target resource MUST NOT evaluate the conditional request header fields defined by this specification, and it MUST forward them if the request is forwarded, since the generating client intends that they be evaluated by a server that can provide a current representation." | MUST NOT, MUST | Not applicable | Proxy or intermediary only. |
| "Likewise, a server MUST ignore the conditional request header fields defined by this specification when received with a request method that does not involve the selection or modification of a selected representation, such as CONNECT, OPTIONS, or TRACE." | MUST | Not applicable | Server-only. |

### §13.2.2 Precedence of Preconditions

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A recipient cache or origin server MUST evaluate the request preconditions defined by this specification in the following order:" | MUST | Not applicable | Cache or origin server only. |

### §14 Range Requests

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Range requests are an OPTIONAL feature of HTTP, designed so that recipients not implementing this feature (or not supporting it for the target resource) can respond as if it is a normal GET request without impacting interoperability." | OPTIONAL | Implemented | The client makes no range request of its own, which the clause permits; a caller sends `Range` through a request modifier, and a 200 or 206 answer is a response. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are"; `RESTServiceTransportTests.swift`: "A 1xx, 2xx or 3xx answer from the transport arrives as the response, unchanged" |

### §14.1 Range Units

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `range-unit = token` | ABNF | Missing | No typed value. REST-106 |

### §14.1.1 Range Specifiers

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `ranges-specifier = range-unit "=" range-set` | ABNF | Missing | No typed value. REST-106 |
| `range-set = 1#range-spec` | ABNF | Missing | No typed value. REST-106 |
| `range-spec = int-range / suffix-range / other-range` | ABNF | Missing | No typed value. REST-106 |
| `int-range = first-pos "-" [ last-pos ]` | ABNF | Missing | No typed value. REST-106 |
| `first-pos = 1*DIGIT` | ABNF | Missing | No typed value. REST-106 |
| `last-pos = 1*DIGIT` | ABNF | Missing | No typed value. REST-106 |
| `suffix-range = "-" suffix-length` | ABNF | Missing | No typed value. REST-106 |
| `suffix-length = 1*DIGIT` | ABNF | Missing | No typed value. REST-106 |
| `other-range = 1*( %x21-2B / %x2D-7E )` | ABNF | Missing | No typed value. REST-106 |

### §14.1.2 Byte Ranges

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Since there is no predefined limit to the length of content, recipients MUST anticipate potentially large decimal numerals and prevent parsing errors due to integer conversion overflows." | MUST | Missing | No parser reads a byte range's positions or lengths. REST-106 |

### §14.2 Range

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Range = ranges-specifier` | ABNF | Missing | No typed value. REST-106 |
| "A server MAY ignore the Range header field." | MAY | Not applicable | Server-only. |
| "A server MUST ignore a Range header field received with a request method that is unrecognized or for which range handling is not defined." | MUST | Not applicable | Server-only. |
| "An origin server MUST ignore a Range header field that contains a range unit it does not understand." | MUST | Not applicable | Origin server only. |
| "A proxy MAY discard a Range header field that contains a range unit it does not understand." | MAY | Not applicable | Proxy or intermediary only. |
| "A server that supports range requests MAY ignore or reject a Range header field that contains an invalid ranges-specifier (Section 14.1.1), a ranges-specifier with more than two overlapping ranges, or a set of many small ranges that are not listed in ascending order, since these are indications of either a broken client or a deliberate denial-of-service attack (Section 17.15)." | MAY | Not applicable | Server-only. |
| "A client SHOULD NOT request multiple ranges that are inherently less efficient to process and transfer than a single range that encompasses the same data." | SHOULD NOT | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "A server that supports range requests MAY ignore a Range header field when the selected representation has no content (i.e., the selected representation's data is of zero length)." | MAY | Not applicable | Server-only. |
| "A client that is requesting multiple ranges SHOULD list those ranges in ascending order (the order in which they would typically be received in a complete representation) unless there is a specific need to request a later part earlier." | SHOULD | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "If all of the preconditions are true, the server supports the Range header field for the target resource, the received Range field-value contains a valid ranges-specifier with a range-unit supported for that target resource, and that ranges-specifier is satisfiable with respect to the selected representation, the server SHOULD send a 206 (Partial Content) response with content containing one or more partial representations that correspond to the satisfiable range-spec(s) requested." | SHOULD | Not applicable | Server-only. |
| "If all of the preconditions are true, the server supports the Range header field for the target resource, the received Range field-value contains a valid ranges-specifier, and either the range-unit is not supported for that target resource or the ranges-specifier is unsatisfiable with respect to the selected representation, the server SHOULD send a 416 (Range Not Satisfiable) response." | SHOULD | Not applicable | Server-only. |

### §14.3 Accept-Ranges

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Accept-Ranges = acceptable-ranges` | ABNF | Missing | No typed value. REST-106 |
| `acceptable-ranges = 1#range-unit` | ABNF | Missing | No typed value. REST-106 |
| "A client MAY generate range requests regardless of having received an Accept-Ranges field." | MAY | Implemented | A caller sends `Range` through a request modifier whatever an earlier response said; the client reads no Accept-Ranges. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "Conversely, a client MUST NOT assume that receiving an Accept-Ranges field means that future range requests will return partial responses." | MUST NOT | Implemented | The client reads no Accept-Ranges and assumes nothing from it; every field reaches the caller unchanged. `URLSessionTransportContractTests.swift`: "Any status, header field and body the server answers with reach the answer unchanged" |
| "A server that does not support any kind of range request for the target resource MAY send" | MAY | Not applicable | Server-only. |
| "The Accept-Ranges field MAY be sent in a trailer section, but is preferred to be sent as a header field because the information is particularly useful for restarting large information transfers that have failed in mid-content (before the trailer section is received)." | MAY | Not applicable | Server-only. |

### §14.4 Content-Range

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Content-Range = range-unit SP ( range-resp / unsatisfied-range )` | ABNF | Missing | No typed value. REST-106 |
| `range-resp = incl-range "/" ( complete-length / "*" )` | ABNF | Missing | No typed value. REST-106 |
| `incl-range = first-pos "-" last-pos` | ABNF | Missing | No typed value. REST-106 |
| `unsatisfied-range = "*/" complete-length` | ABNF | Missing | No typed value. REST-106 |
| `complete-length = 1*DIGIT` | ABNF | Missing | No typed value. REST-106 |
| "If a 206 (Partial Content) response contains a Content-Range header field with a range unit (Section 14.1) that the recipient does not understand, the recipient MUST NOT attempt to recombine it with a stored representation." | MUST NOT | Not applicable | The client stores no representation and recombines nothing; caching is left to the transport's cache (D10). |
| "A proxy that receives such a message SHOULD forward it downstream." | SHOULD | Not applicable | Proxy or intermediary only. |
| "A server MUST ignore a Content-Range header field received in a request with a method for which Content-Range support is not defined." | MUST | Not applicable | Server-only. |
| "For byte ranges, a sender SHOULD indicate the complete length of the representation from which the range has been extracted, unless the complete length is unknown or difficult to determine." | SHOULD | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "The recipient of an invalid Content-Range MUST NOT attempt to recombine the received content with a stored representation." | MUST NOT | Not applicable | The client stores no representation and recombines nothing; caching is left to the transport's cache (D10). |
| "A server generating a 416 (Range Not Satisfiable) response to a byte-range request SHOULD send a Content-Range header field with an unsatisfied-range value, as in the following example:" | SHOULD | Not applicable | Server-only. |

### §14.5 Partial PUT

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "An origin server SHOULD respond with a 400 (Bad Request) status code if it receives Content-Range on a PUT for a target resource that does not support partial PUT requests." | SHOULD | Not applicable | Origin server only. |

### §15 Status Codes

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "However, a client MUST understand the class of any status code, as indicated by the first digit, and treat an unrecognized status code as being equivalent to the x00 status code of that class." | MUST | Implemented | The client classifies a status by its first digit, so a 4xx it has no name for throws ``HTTPClientError`` and a 5xx ``HTTPServerError``, as a 400 and a 500 do. `HTTPErrorStatusTests.swift`: "A code at each class boundary, named by HTTPTypes or not, is a response below 400 and its class's error from 400"; `ResponseStatusTests.swift`: "A status's kind is its class, by the code's first digit, at each class's boundaries" |
| "A client that receives a response with an invalid status code SHOULD process the response as if it had a 5xx (Server Error) status code." | SHOULD | Deviates | A code outside 100 through 599 has the `invalid` kind, and the client returns it as a response rather than throwing ``HTTPServerError`` (`Sources/RESTService/Client/_RESTService.swift`). `ResponseStatusTests.swift`: "A code outside 100 through 599 is an invalid status". REST-107 |

### §15.2 Informational 1xx

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Since HTTP/1.0 did not define any 1xx status codes, a server MUST NOT send a 1xx response to an HTTP/1.0 client." | MUST NOT | Not applicable | Server-only. |
| "A client MUST be able to parse one or more 1xx responses received prior to a final response, even if the client does not expect one." | MUST | Implemented | Each transport's HTTP stack reads every interim response and hands on only the final one. AsyncHTTPClient passes over each head below 200 but 101, which is no interim response in HTTP/1.1, since the connection then switches protocols. `AsyncHTTPClientTransportSpecConformanceTests.swift`: "One or more 1xx responses before the final one are read and passed over: the caller gets the final response's status, fields and body (RFC 9110 §15.2)", for a 103, a 100 then a 103, and an unassigned 150, buffered and streamed. A stubbed session can't send a 1xx, since its protocol stands in for the HTTP stack that reads them; a loopback check showed Apple's URLSession on macOS and swift-corelibs-foundation 6.4.3 on Linux passing over the same three and handing on only the 200 (`URLSessionTransportSpecConformanceTests.swift` says so). |
| "A user agent MAY ignore unexpected 1xx responses." | MAY | Implemented | The client takes the option: it ignores every 1xx before the final response, and the caller sees none of an interim response's fields. `AsyncHTTPClientTransportSpecConformanceTests.swift`: "One or more 1xx responses before the final one are read and passed over: the caller gets the final response's status, fields and body (RFC 9110 §15.2)", where neither a 103's Link nor a 150's field reaches the caller. A loopback check showed both URLSession stacks doing the same (`URLSessionTransportSpecConformanceTests.swift` says so). |
| "A proxy MUST forward 1xx responses unless the proxy itself requested the generation of the 1xx response." | MUST | Not applicable | Proxy or intermediary only. |

### §15.2.2 101 Switching Protocols

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The server MUST generate an Upgrade header field in the response that indicates which protocol(s) will be in effect after this response." | MUST | Not applicable | Server-only. |

### §15.3.1 200 OK

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "In 200 responses to GET or HEAD, an origin server SHOULD send any available validator fields (Section 8.8) for the selected representation, with both a strong entity tag and a Last-Modified date being preferred." | SHOULD | Not applicable | Origin server only. |

### §15.3.6 205 Reset Content

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Since the 205 status code implies that no additional content will be provided, a server MUST NOT generate content in a 205 response." | MUST NOT | Not applicable | Server-only. |

### §15.3.7 206 Partial Content

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A client MUST inspect a 206 response's Content-Type and Content-Range field(s) to determine what parts are enclosed and whether additional requests are needed." | MUST | Missing | A 206 is a response like any 2xx; ``MediaType`` reads its Content-Type, but no typed value reads its Content-Range. REST-106 |
| "A server that generates a 206 response MUST generate the following header fields, in addition to those required in the subsections below, if the field would have been sent in a 200 (OK) response to the same request:" | MUST | Not applicable | Server-only. |
| "A sender that generates a 206 response to a request with an If-Range header field SHOULD NOT generate other representation header fields beyond those required because the client already has a prior response containing those header fields." | SHOULD NOT | Not applicable | Server-only. |
| "Otherwise, a sender MUST generate all of the representation header fields that would have been sent in a 200 (OK) response to the same request." | MUST | Not applicable | Server-only. |

### §15.3.7.1 Single Part

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If a single part is being transferred, the server generating the 206 response MUST generate a Content-Range header field, describing what range of the selected representation is enclosed, and a content consisting of the range." | MUST | Not applicable | Server-only. |

### §15.3.7.2 Multiple Parts

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If multiple parts are being transferred, the server generating the 206 response MUST generate "multipart/byteranges" content, as defined in Section 14.6, and a Content-Type header field containing the "multipart/byteranges" media type and its required boundary parameter." | MUST | Not applicable | Server-only. |
| "To avoid confusion with single-part responses, a server MUST NOT generate a Content-Range header field in the HTTP header section of a multiple part response (this field will be sent in each part instead)." | MUST NOT | Not applicable | Server-only. |
| "Within the header area of each body part in the multipart content, the server MUST generate a Content-Range header field corresponding to the range being enclosed in that body part." | MUST | Not applicable | Server-only. |
| "If the selected representation would have had a Content-Type header field in a 200 (OK) response, the server SHOULD generate that same Content-Type header field in the header area of each body part." | SHOULD | Not applicable | Server-only. |
| "When multiple ranges are requested, a server MAY coalesce any of the ranges that overlap, or that are separated by a gap that is smaller than the overhead of sending multiple parts, regardless of the order in which the corresponding range-spec appeared in the received Range header field." | MAY | Not applicable | Server-only. |
| "A server MUST NOT generate a multipart response to a request for a single range, since a client that does not request multiple parts might not support multipart responses." | MUST NOT | Not applicable | Server-only. |
| "However, a server MAY generate a "multipart/byteranges" response with only a single body part if multiple ranges were requested and only one range was found to be satisfiable or only one range remained after coalescing." | MAY | Not applicable | Server-only. |
| "A client that cannot process a "multipart/byteranges" response MUST NOT generate a request that asks for multiple ranges." | MUST NOT | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "A server that generates a multipart response SHOULD send the parts in the same order that the corresponding range-spec appeared in the received Range header field, excluding those ranges that were deemed unsatisfiable or that were coalesced into other ranges." | SHOULD | Not applicable | Server-only. |
| "A client that receives a multipart response MUST inspect the Content-Range header field present in each body part in order to determine which range is contained in that body part; a client cannot rely on receiving the same ranges that it requested, nor the same order that it requested." | MUST | Not applicable | The client parses no multipart body; a body is the caller's bytes, and decoding is RESTServiceContent's (D7). |

### §15.3.7.3 Combining Parts

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A client that has received multiple partial responses to GET requests on a target resource MAY combine those responses into a larger continuous range if they share the same strong validator." | MAY | Not applicable | The client stores and combines no partial responses; caching is left to the transport's cache (D10). |
| "If all of the matching stored responses are 206 responses, then the stored response with the most recent header fields is used as the source of header fields for the combined response, except that the client MUST use other header fields provided in the new response, aside from Content-Range, to replace all instances of the corresponding header fields in the stored response." | MUST | Not applicable | The client stores and combines no partial responses; caching is left to the transport's cache (D10). |
| "If the union consists of the entire range of the representation, then the client MUST process the combined response as if it were a complete 200 (OK) response, including a Content-Length header field that reflects the complete length." | MUST | Not applicable | The client stores and combines no partial responses; caching is left to the transport's cache (D10). |
| "Otherwise, the client MUST process the set of continuous ranges as one of the following: an incomplete 200 (OK) response if the combined response is a prefix of the representation, a single 206 (Partial Content) response containing "multipart/byteranges" content, or multiple 206 (Partial Content) responses, each with one continuous range that is indicated by a Content-Range header field." | MUST | Not applicable | The client stores and combines no partial responses; caching is left to the transport's cache (D10). |

### §15.4 Redirection 3xx

Both transports follow redirects in their own HTTP stack: the URLSession transport through its
session, with a task delegate (`Sources/RESTServiceURLSession/Transport/RedirectDelegate.swift`)
that edits each redirected request, and the AsyncHTTPClient transport through the `HTTPClient`'s
redirect configuration, which the transport doesn't see. The redirect steps are quoted one per row.

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If a Location header field (Section 10.2.2) is provided, the user agent MAY automatically redirect its request to the URI referenced by the Location field value, even if the specific status code is not understood." | MAY | Implemented | Each transport follows the redirects its stack knows, and a 3xx it doesn't follow is the response. `RESTServiceRedirectTests.swift`: "A followed redirect sends exactly two requests and answers with the target's response, every time"; `AsyncHTTPClientTransportContractTests.swift`: "After a redirect the client follows, the answer's URL is the one the redirect reached, and its response is that URL's"; `RESTServiceTransportTests.swift`: "A 1xx, 2xx or 3xx answer from the transport arrives as the response, unchanged" |
| "When automatically following a redirected request, the user agent SHOULD resend the original request message with the following modifications:" | SHOULD | Deviates | On Apple platforms the URLSession transport resends a 307's or 308's body with its content fields. `RESTServiceRedirectTests.swift`: "A 308 within the origin resends the body with its content-specific fields", "A 307 to another origin resends the body with its Content-Type". On Linux, swift-corelibs-foundation 6.4.3 resends every redirect it follows with no body, whatever request the delegate returns, so a 307 or 308 loses its content; the AsyncHTTPClient transport resends it there. REST-55, REST-71 |
| "…with the following modifications:" (1) "Replace the target URI with the URI referenced by the redirection response's Location header field value after resolving it relative to the original request's target URI." | SHOULD | Implemented | Each transport sends the redirected request to the Location's URL, and the response's ``RESTServiceResponse/url`` is the URL it reached. `RESTServiceResponseURLTests.swift`: "After a 307 to another path, the response's url is the redirect's target"; `AsyncHTTPClientTransportContractTests.swift`: "After a redirect the client follows, the answer's URL is the one the redirect reached, and its response is that URL's" |
| "…with the following modifications:" (2) "Remove header fields that were automatically generated by the implementation, replacing them with updated values as appropriate to the new request. This includes: Connection-specific header fields (see Section 7.6.1), Header fields specific to the client's proxy configuration, including (but not limited to) Proxy-Authorization, Origin-specific header fields (if any), including (but not limited to) Host, Validating header fields that were added by the implementation's cache (e.g., If-None-Match, If-Modified-Since), and Resource-specific header fields, including (but not limited to) Referer, Origin, Authorization, and Cookie." | SHOULD | Missing (untested) | The URLSession transport drops `Authorization`, `Proxy-Authorization` and `Cookie` from a redirect to another origin, and within the origin sends the request's own `Cookie` rather than the session's stored cookies. `RESTServiceRedirectTests.swift`: "A redirect to another origin carries none of the configured header fields and no Cookie, Authorization or Proxy-Authorization", "A redirect within the origin sends the request's own Cookie, not the cookies the session stores for its URL". AsyncHTTPClient drops `Origin`, `Cookie`, `Authorization` and `Proxy-Authorization` from a redirect to another origin, and no test pins it. REST-109 |
| "…with the following modifications:" (3) "Consider removing header fields that were not automatically generated by the implementation (i.e., those present in the request because they were added by the calling context) where there are security implications; this includes but is not limited to Authorization and Cookie." | SHOULD | Missing (untested) | The URLSession transport removes every field the request was sent with, the configured defaults and the modifier's alike, from a redirect to another origin. `RESTServiceRedirectTests.swift`: "A redirect to another origin carries none of the fields the request modifier set"; `RESTServiceRedirectPropertyTests.swift`: "A redirect keeps the fields the client sent exactly when its target has the origin of the URL redirected, whatever the two are". AsyncHTTPClient keeps every other field the request was sent with, and no test pins what crosses. REST-109 |
| "…with the following modifications:" (4) "Change the request method according to the redirecting status code's semantics, if applicable." | SHOULD | Missing (untested) | The URLSession transport turns a POST answered by a 301, 302 or 303 into a GET, and keeps the method of a 307 or 308. `RESTServiceRedirectTests.swift`: "A 301, 302 or 303 that turns a POST into a GET sends no content-specific field and no body"; `RESTServiceRedirectPropertyTests.swift`: "A redirect drops the content-specific fields exactly when it turns another method into GET, whatever the method and redirect status". No test pins the AsyncHTTPClient transport's method changes. REST-109 |
| "…with the following modifications:" (5) "If the request method has been changed to GET or HEAD, remove content-specific header fields, including (but not limited to) Content-Encoding, Content-Language, Content-Location, Content-Type, Content-Length, Digest, Last-Modified." | SHOULD | Deviates | The URLSession transport removes all seven fields and the body. `RESTServiceRedirectTests.swift`: "A 301, 302 or 303 that turns a POST into a GET sends no content-specific field and no body"; `RESTServiceRedirectPropertyTests.swift`: "A redirect drops the content-specific fields exactly when it turns another method into GET, whatever the method and redirect status". AsyncHTTPClient drops only the body, `Content-Length` and `Content-Type`, so `Content-Encoding`, `Content-Language`, `Content-Location`, `Digest` and `Last-Modified` reach the GET. REST-109 |
| "A client SHOULD detect and intervene in cyclical redirections (i.e., "infinite" redirection loops)." | SHOULD | Implemented | Each transport's stack ends a redirect loop, and the caller gets ``RESTServiceError/transportFailed(_:request:)`` with ``TransportFailure/other``. URLSession fails a task that would follow its 21st redirect, so a cycle of any length ends after 21 requests. AsyncHTTPClient's default redirect configuration refuses to send a request to a URL the chain has already visited, so a cycle of n URLs ends after n requests, and a client configured to allow cycles still stops at its redirect limit. `RESTServiceRedirectTests.swift`: "A redirect cycle ends after 21 requests with transportFailed(.other), buffered or streamed (RFC 9110 §15.4)"; `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A redirect cycle is detected: the request at each URL of the cycle is sent once, then transportFailed(.other) (RFC 9110 §15.4)", "A client configured to allow redirect cycles still stops at its redirect limit, with transportFailed(.other) (RFC 9110 §15.4)" |

### §15.4.1 300 Multiple Choices

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If the server has a preferred choice, the server SHOULD generate a Location header field containing a preferred choice's URI reference." | SHOULD | Not applicable | Server-only. |
| "The user agent MAY use the Location field value for automatic redirection." | MAY | Implemented | Whether a 300 is followed is the transport's redirect policy; one it doesn't follow is the response. `RESTServiceTransportTests.swift`: "A 1xx, 2xx or 3xx answer from the transport arrives as the response, unchanged" |
| "For request methods other than HEAD, the server SHOULD generate content in the 300 response containing a list of representation metadata and URI reference(s) from which the user or user agent can choose the one most preferred." | SHOULD | Not applicable | Server-only. |
| "The user agent MAY make a selection from that list automatically if it understands the provided media type." | MAY | Implemented | The client selects nothing, which the clause permits; the 300 and its body are the response. `RESTServiceTransportTests.swift`: "A 1xx, 2xx or 3xx answer from the transport arrives as the response, unchanged" |

### §15.4.2 301 Moved Permanently

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The server SHOULD generate a Location header field in the response containing a preferred URI reference for the new permanent URI." | SHOULD | Not applicable | Server-only. |
| "The user agent MAY use the Location field value for automatic redirection." | MAY | Implemented | Both transports follow a 301 by default. `RESTServiceRedirectTests.swift`: "A 301, 302 or 303 that turns a POST into a GET sends no content-specific field and no body"; `AsyncHTTPClientTransportContractTests.swift`: "After a redirect the client follows, the answer's URL is the one the redirect reached, and its response is that URL's" |
| "For historical reasons, a user agent MAY change the request method from POST to GET for the subsequent request." | MAY | Implemented | The URLSession transport takes the option, and sends no content with the GET. `RESTServiceRedirectTests.swift`: "A 301, 302 or 303 that turns a POST into a GET sends no content-specific field and no body" |

### §15.4.3 302 Found

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The server SHOULD generate a Location header field in the response containing a URI reference for the different URI." | SHOULD | Not applicable | Server-only. |
| "The user agent MAY use the Location field value for automatic redirection." | MAY | Implemented | Both transports follow a 302 by default. `RESTServiceRedirectTests.swift`: "A 301, 302 or 303 that turns a POST into a GET sends no content-specific field and no body"; `AsyncHTTPClientTransportContractTests.swift`: "After a redirect the client follows, the answer's URL is the one the redirect reached, and its response is that URL's" |
| "For historical reasons, a user agent MAY change the request method from POST to GET for the subsequent request." | MAY | Implemented | The URLSession transport takes the option, and sends no content with the GET. `RESTServiceRedirectTests.swift`: "A 301, 302 or 303 that turns a POST into a GET sends no content-specific field and no body" |

### §15.4.5 304 Not Modified

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The server generating a 304 response MUST generate any of the following header fields that would have been sent in a 200 (OK) response to the same request:" | MUST | Not applicable | Server-only. |
| "Since the goal of a 304 response is to minimize information transfer when the recipient already has one or more cached representations, a sender SHOULD NOT generate representation metadata other than the above listed fields unless said metadata exists for the purpose of guiding cache updates (e.g., Last-Modified might be useful if the response does not have an ETag field)." | SHOULD NOT | Not applicable | Server-only. |
| "If the conditional request originated with an outbound client, such as a user agent with its own cache sending a conditional GET to a shared proxy, then the proxy SHOULD forward the 304 response to that client." | SHOULD | Not applicable | Proxy or intermediary only. |

### §15.4.8 307 Temporary Redirect

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The 307 (Temporary Redirect) status code indicates that the target resource resides temporarily under a different URI and the user agent MUST NOT change the request method if it performs an automatic redirection to that URI." | MUST NOT | Missing (untested) | The URLSession transport keeps a 307's method. `RESTServiceRedirectTests.swift`: "A 307 to another origin resends the body with its Content-Type"; `RESTServiceRedirectPropertyTests.swift`: "A redirect drops the content-specific fields exactly when it turns another method into GET, whatever the method and redirect status". No test pins the AsyncHTTPClient transport's. REST-109 |
| "The server SHOULD generate a Location header field in the response containing a URI reference for the different URI." | SHOULD | Not applicable | Server-only. |
| "The user agent MAY use the Location field value for automatic redirection." | MAY | Implemented | Both transports follow a 307 by default. `RESTServiceResponseURLTests.swift`: "After a 307 to another path, the response's url is the redirect's target"; `AsyncHTTPClientTransportContractTests.swift`: "After a redirect the client follows, the answer's URL is the one the redirect reached, and its response is that URL's" |

### §15.4.9 308 Permanent Redirect

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The server SHOULD generate a Location header field in the response containing a preferred URI reference for the new permanent URI." | SHOULD | Not applicable | Server-only. |
| "The user agent MAY use the Location field value for automatic redirection." | MAY | Implemented | Both transports follow a 308 by default. `RESTServiceRedirectTests.swift`: "A 308 within the origin resends the body with its content-specific fields"; `AsyncHTTPClientTransportContractTests.swift`: "After a redirect the client follows, the answer's URL is the one the redirect reached, and its response is that URL's" |

### §15.5 Client Error 4xx

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Except when responding to a HEAD request, the server SHOULD send a representation containing an explanation of the error situation, and whether it is a temporary or permanent condition." | SHOULD | Not applicable | Server-only. |
| "User agents SHOULD display any included representation to the user." | SHOULD | Implemented | The library has no display; it hands the representation to the caller as the body of the thrown ``HTTPClientError``. `HTTPErrorStatusTests.swift`: "An HTTPClientError carries the response's status, header fields and body" |

### §15.5.2 401 Unauthorized

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The server generating a 401 response MUST send a WWW-Authenticate header field (Section 11.6.1) containing at least one challenge applicable to the target resource." | MUST | Not applicable | Server-only. |
| "The user agent MAY repeat the request with a new or replaced Authorization header field (Section 11.6.2)." | MAY | Not applicable | Repeating a request with credentials is an auth flow, outside the charter (N8); a 401 throws ``HTTPClientError/unauthorized`` carrying its challenges. |
| "If the 401 response contains the same challenge as the prior response, and the user agent has already attempted authentication at least once, then the user agent SHOULD present the enclosed representation to the user, since it usually contains relevant diagnostic information." | SHOULD | Not applicable | Attempting authentication is an auth flow, outside the charter (N8). |

### §15.5.4 403 Forbidden

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The client SHOULD NOT automatically repeat the request with the same credentials." | SHOULD NOT | Implemented | The client never repeats a request on its own, and the opt-in operators retry only a 408, 429 or 503, so a 403 throws ``HTTPClientError/forbidden`` unretried. `RetryTransportFailuresTests.swift`: "Another error status passes through unchanged, without a retry"; `RespondToRateLimitingTests.swift`: "Another error status passes through unchanged, without a retry" |
| "The client MAY repeat the request with new or different credentials." | MAY | Not applicable | Repeating a request with credentials is an auth flow, outside the charter (N8). |
| "An origin server that wishes to "hide" the current existence of a forbidden target resource MAY instead respond with a status code of 404 (Not Found)." | MAY | Not applicable | Origin server only. |

### §15.5.6 405 Method Not Allowed

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The origin server MUST generate an Allow header field in a 405 response containing a list of the target resource's currently supported methods." | MUST | Not applicable | Origin server only. |

### §15.5.7 406 Not Acceptable

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The server SHOULD generate content containing a list of available representation characteristics and corresponding resource identifiers from which the user or user agent can choose the one most appropriate." | SHOULD | Not applicable | Server-only. |
| "A user agent MAY automatically select the most appropriate choice from that list." | MAY | Implemented | The client selects nothing, which the clause permits; a 406 throws ``HTTPClientError/notAcceptable`` with its body. `HTTPErrorStatusPropertyTests.swift`: "A status is thrown exactly when it is 400 through 599, as its class's error" |

### §15.5.8 407 Proxy Authentication Required

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The proxy MUST send a Proxy-Authenticate header field (Section 11.7.1) containing a challenge applicable to that proxy for the request." | MUST | Not applicable | Proxy or intermediary only. |
| "The client MAY repeat the request with a new or replaced Proxy-Authorization header field (Section 11.7.2)." | MAY | Not applicable | Repeating a request with credentials is an auth flow, outside the charter (N8); a 407 throws ``HTTPClientError/proxyAuthenticationRequired`` carrying its challenges. |

### §15.5.9 408 Request Timeout

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If the client has an outstanding request in transit, it MAY repeat that request." | MAY | Implemented | ``Afluent/AsynchronousUnitOfWork/retryTransportFailures(retries:backoff:retryingNonIdempotentMethods:)`` repeats a request answered 408 when its method is idempotent, or when the caller opts in. `RetryTransportFailuresTests.swift`: "A 408 to a GET is sent again, and returns the success"; `RetryTransportFailuresTests.swift`: "A 408 to a POST throws HTTPClientError.requestTimeout unretried, and is sent again when the caller opts in" |

### §15.5.10 409 Conflict

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The server SHOULD generate content that includes enough information for a user to recognize the source of the conflict." | SHOULD | Not applicable | Server-only. |

### §15.5.12 411 Length Required

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The client MAY repeat the request if it adds a valid Content-Length header field containing the length of the request content." | MAY | Implemented | The client doesn't repeat it, which the clause permits; a 411 throws ``HTTPClientError/lengthRequired``. The transports send Content-Length whenever the body's length is known. `HTTPErrorStatusPropertyTests.swift`: "A status is thrown exactly when it is 400 through 599, as its class's error"; `AsyncHTTPClientTransportStreamingTests.swift`: "A request body of known length reaches the server whole, with that Content-Length" |

### §15.5.14 413 Content Too Large

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The server MAY terminate the request, if the protocol version in use allows it; otherwise, the server MAY close the connection." | MAY | Not applicable | Server-only. |
| "If the condition is temporary, the server SHOULD generate a Retry-After header field to indicate that it is temporary and after what time the client MAY try again." | SHOULD, MAY | Implemented | The SHOULD is the server's. The client doesn't try again on its own, which the MAY permits: a 413 throws ``HTTPClientError/contentTooLarge`` with its fields, from which a caller reads its ``RetryAfter``. `HTTPErrorStatusTests.swift`: "An HTTPClientError carries the response's status, header fields and body" |

### §15.5.17 416 Range Not Satisfiable

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A server that generates a 416 response to a byte-range request SHOULD generate a Content-Range header field specifying the current length of the selected representation (Section 14.4)." | SHOULD | Not applicable | Server-only. |

### §15.5.20 421 Misdirected Request

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A client that receives a 421 (Misdirected Request) response MAY retry the request, whether or not the request method is idempotent, over a different connection, such as a fresh connection specific to the target resource's origin, or via an alternative service [ALTSVC]." | MAY | Implemented | The client doesn't retry it, which the clause permits; a 421 throws ``HTTPClientError/misdirectedRequest``. `HTTPErrorStatusPropertyTests.swift`: "A status is thrown exactly when it is 400 through 599, as its class's error" |
| "A proxy MUST NOT generate a 421 response." | MUST NOT | Not applicable | Proxy or intermediary only. |

### §15.5.22 426 Upgrade Required

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The server MUST send an Upgrade header field in a 426 response to indicate the required protocol(s) (Section 7.8)." | MUST | Not applicable | Server-only. |

### §15.6 Server Error 5xx

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Except when responding to a HEAD request, the server SHOULD send a representation containing an explanation of the error situation, and whether it is a temporary or permanent condition." | SHOULD | Not applicable | Server-only. |
| "A user agent SHOULD display any included representation to the user." | SHOULD | Implemented | The library has no display; it hands the representation to the caller as the body of the thrown ``HTTPServerError``. `HTTPErrorStatusTests.swift`: "An HTTPServerError carries the response's status, header fields and body" |

### §15.6.4 503 Service Unavailable

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The server MAY send a Retry-After header field (Section 10.2.3) to suggest an appropriate amount of time for the client to wait before retrying the request." | MAY | Not applicable | Server-only. |

### §15.6.6 505 HTTP Version Not Supported

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The server SHOULD generate a representation for the 505 response that describes why that version is not supported and what other protocols are supported by that server." | SHOULD | Not applicable | Server-only. |

## RFC 5789

RFC 5789, PATCH Method for HTTP.

### §2 The PATCH Method

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If the Request-URI does not point to an existing resource, the server MAY create a new resource, depending on the patch document type (whether it can logically modify a null resource) and permissions, etc." | MAY | Not applicable | Server-only. |
| "The PATCH method affects the resource identified by the Request-URI, and it also MAY have side effects on other resources; i.e., new resources may be created, or existing ones modified, by the application of a PATCH." | MAY | Not applicable | Server-only; it describes what applying a PATCH may do. |
| "Clients using this kind of patch application SHOULD use a conditional request such that the request will fail if the resource has been updated since the client last accessed the resource." | SHOULD | Not applicable | Whether a patch format needs a known base point is for the service built on RESTService to know (N1); it sends ``IfMatch`` through a request modifier. |
| "The server MUST apply the entire set of changes atomically and never provide (e.g., in response to a GET during this operation) a partially modified representation." | MUST | Not applicable | Server-only. |
| "If the entire patch document cannot be successfully applied, then the server MUST NOT apply any of the changes." | MUST NOT | Not applicable | Server-only. |
| "If the request passes through a cache and the Request-URI identifies one or more currently cached entities, those entries SHOULD be treated as stale." | SHOULD | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "A cached PATCH response can only be used to respond to subsequent GET and HEAD requests; it MUST NOT be used to respond to other methods (in particular, PATCH)." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "Note that entity-headers contained in the request apply only to the contained patch document and MUST NOT be applied to the resource being modified." | MUST NOT | Not applicable | Server-only. |
| "Servers SHOULD NOT store such headers except as trace information, and SHOULD NOT use such header values the same way they might be used on PUT requests." | SHOULD NOT | Not applicable | Server-only. |
| "Servers MUST ensure that a received patch document is appropriate for the type of resource identified by the Request-URI." | MUST | Not applicable | Server-only. |

### §2.2 Error Handling

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "When the server determines that the patch document provided by the client is not properly formatted, it SHOULD return a 400 (Bad Request) response." | SHOULD | Not applicable | Server-only. |
| "Such a response SHOULD include an Accept-Patch response header as described in Section 3.1 to notify the client what patch document media types are supported." | SHOULD | Not applicable | Server-only. |
| "The entity body of error responses SHOULD contain enough information to communicate the nature of the error to the client." | SHOULD | Not applicable | Server-only. |

### §3 Advertising Support in OPTIONS

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The PATCH method MAY appear in the "Allow" header even if the Accept-Patch header is absent, in which case the list of allowed patch documents is not advertised." | MAY | Not applicable | Server-only. |

### §3.1 The Accept-Patch Header

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Accept-Patch SHOULD appear in the OPTIONS response for any resource that supports the use of the PATCH method." | SHOULD | Not applicable | Server-only. |
| `Accept-Patch = "Accept-Patch" ":" 1#media-type` | ABNF | Implemented | ``AcceptPatch``, each element read as ``MediaType`` reads one, in RFC 9110 §5.6.1.2's recipient list form. `AcceptPatchTests.swift`: "RFC 5789 §3.1's example parses to one media type with its charset parameter"; `AcceptPatchTests.swift`: "A value with no media type throws MalformedMediaType, as 1#media-type needs one (RFC 9110 §5.6.1.2)"; `AcceptPatchTests.swift`: "An element that is not a media type, or two media types with no comma between them, throws MalformedMediaType"; `AcceptPatchTests.swift`: "Building from no media types throws MalformedMediaType, as 1#media-type needs one"; `AcceptPatchTests.swift`: "A 415 to a PATCH carries an Accept-Patch, read from the thrown HTTPClientError (RFC 5789 §2.2)"; `AcceptPatchPropertyTests.swift`: "Any list of media types serializes and parses back to the same media types, in order, part for part" |

### §5 Security Considerations

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Servers MUST take adequate precautions to ensure that malicious clients cannot consume excessive server resources (e.g., CPU, disk I/O) through the client's use of PATCH." | MUST | Not applicable | Server-only. |

## RFC 6585

RFC 6585, Additional HTTP Status Codes: 428, 429, 431 and 511. Each is a client or server error,
which the client throws as ``HTTPClientError/preconditionRequired``,
``HTTPClientError/tooManyRequests``, ``HTTPClientError/requestHeaderFieldsTooLarge`` and
``HTTPServerError/networkAuthenticationRequired``.

### §3 428 Precondition Required

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Responses using this status code SHOULD explain how to resubmit the request successfully." | SHOULD | Not applicable | Server-only. |
| "Responses with the 428 status code MUST NOT be stored by a cache." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §4 429 Too Many Requests

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The response representations SHOULD include details explaining the condition, and MAY include a Retry-After header indicating how long to wait before making a new request." | SHOULD, MAY | Not applicable | Server-only. The client reads the Retry-After in ``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``. |
| "Responses with the 429 status code MUST NOT be stored by a cache." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §5 431 Request Header Fields Too Large

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The request MAY be resubmitted after reducing the size of the request header fields." | MAY | Implemented | The client doesn't resubmit it, which the clause permits; a 431 throws ``HTTPClientError/requestHeaderFieldsTooLarge`` with its body. `HTTPErrorStatusPropertyTests.swift`: "A status is thrown exactly when it is 400 through 599, as its class's error" |
| "In the latter case, the response representation SHOULD specify which header field was too large." | SHOULD | Not applicable | Server-only. |
| "Responses with the 431 status code MUST NOT be stored by a cache." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §6 511 Network Authentication Required

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The response representation SHOULD contain a link to a resource that allows the user to submit credentials (e.g., with an HTML form)." | SHOULD | Not applicable | Proxy or intermediary only. |
| "Note that the 511 response SHOULD NOT contain a challenge or the login interface itself, because browsers would show the login interface as being associated with the originally requested URL, which may cause confusion." | SHOULD NOT | Not applicable | Proxy or intermediary only. |
| "The 511 status SHOULD NOT be generated by origin servers; it is intended for use by intercepting proxies that are interposed as a means of controlling access to the network." | SHOULD NOT | Not applicable | Origin server only. |
| "Responses with the 511 status code MUST NOT be stored by a cache." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |

## RFC 7725

RFC 7725, An HTTP Status Code to Report Legal Obstacles: 451, which the client throws as
``HTTPClientError/unavailableForLegalReasons`` and counts as heuristically cacheable
(``HTTPTypes/HTTPResponse/Status/isHeuristicallyCacheable``).

### §3 451 Unavailable For Legal Reasons

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Responses using this status code SHOULD include an explanation, in the response body, of the details of the legal demand: the party making it, the applicable legislation or regulation, and what classes of person and resource it applies to." | SHOULD | Not applicable | Server-only. |

### §4 Identifying Blocking Entities

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "When an entity blocks access to a resource and returns status 451, it SHOULD include a "Link" HTTP header field [RFC5988] whose value is a URI reference [RFC3986] identifying itself." | SHOULD | Not applicable | Server-only. |
| "When used for this purpose, the "Link" header field MUST have a "rel" parameter whose value is "blocked-by"." | MUST | Not applicable | Server-only. |

## RFC 9111

RFC 9111, HTTP Caching, as it affects a client that leaves storing responses and judging their
freshness to the transport's cache (D10). That cache is `URLCache` under the URLSession transport.
AsyncHTTPClient has none, and swift-corelibs-foundation's `URLCache` stores nothing, so there a
caller revalidates with the typed validators and conditional-request fields. A rule on what a
cache stores, reuses, validates or invalidates is therefore not applicable. The client reads and
writes ``CacheControl``, ``Age`` and ``Expires``. §5.4 (Pragma) and §5.5 (Warning) state
no requirement: RFC 9111 deprecates Pragma and obsoletes Warning, and the client sends neither of
its own.

### §1 Introduction

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Any client or server MAY use a cache, though not when acting as a tunnel (Section 3.7 of [HTTP])." | MAY | Not applicable | Caching is left to the transport's cache, `URLCache` (D10). |

### §1.2.1 Imported Rules

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `HTTP-date = <HTTP-date, see [HTTP], Section 5.6.7>` | ABNF | Implemented | `HeaderFields/Dates/HTTPDate.swift`, behind ``OriginationDate``, ``LastModified``, ``Expires``, ``RetryAfter``, ``IfModifiedSince`` and ``IfUnmodifiedSince``. `HTTPDateFieldTests.swift`: "Each of the three HTTP-date forms parses to the same instant"; `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter" |
| `OWS = <OWS, see [HTTP], Section 5.6.3>` | ABNF | Implemented | `HeaderFields/Parsing/OptionalWhitespace.swift`, around each element of ``CacheControl``. `CacheControlTests.swift`: "Optional whitespace around each directive and empty list elements are skipped" |
| `field-name = <field-name, see [HTTP], Section 5.1>` | ABNF | Implemented | A `no-cache` or `private` argument is read as a list of swift-http-types `HTTPField.Name`, which only a token makes. ``CacheControl/Directive/noCache(fieldNames:)``. `CacheControlTests.swift`: "no-cache and private read a quoted list of field names, in order"; `HTTPFieldNameTests.swift`: "A field name that isn't a token has no HTTPField.Name, so no request can carry it (RFC 9110 §5.1)" |
| `quoted-string = <quoted-string, see [HTTP], Section 5.6.4>` | ABNF | Implemented | `HeaderFields/Parsing/QuotedString.swift`, behind ``CacheControl``. `CacheControlTests.swift`: "Delta-seconds in the quoted-string form parses as in the token form"; `MediaTypeTests.swift`: "A quoted-string is read without its quotes, each quoted-pair as the character after the backslash" |
| `token = <token, see [HTTP], Section 5.6.2>` | ABNF | Implemented | `HeaderFields/Parsing/Token.swift`, behind ``CacheControl``. `CacheControlTests.swift`: "Directive names compare case-insensitively"; `MediaTypeTests.swift`: "Every tchar may appear in a token" |

### §1.2.2 Delta Seconds

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `delta-seconds = 1*DIGIT` | ABNF | Implemented | `HeaderFields/Parsing/DeltaSeconds.swift`, behind ``Age``, ``CacheControl/Directive/maxAge(_:)`` and the other directives that take seconds; an argument that isn't `1*DIGIT` keeps the directive as an ``CacheControl/Directive/extension(_:)``. `CacheControlTests.swift`: "Delta-seconds past 2^31 reads as 2^31, and up to it as written"; `CacheControlTests.swift`: "A defined directive with an argument its definition doesn't allow is kept as an extension, as written" |
| "If a cache receives a delta-seconds value greater than the greatest integer it can represent, or if any of its subsequent calculations overflows, the cache MUST consider the value to be 2147483648 (2^31) or the greatest positive integer it can conveniently represent." | MUST | Implemented | The client is no cache, but it reads delta-seconds as the clause has a cache read them: `HeaderFields/Parsing/DeltaSeconds.swift` clamps a value past 2^31 to 2^31, for ``Age``, ``CacheControl`` and ``RetryAfter`` alike. `AgeTests.swift`: "Delta-seconds of 2^31 and above reads as 2^31, as RFC 9111 §1.2.2 reads a value too large to represent"; `CacheControlTests.swift`: "Delta-seconds past 2^31 reads as 2^31, and up to it as written"; `RetryAfterTests.swift`: "Delay-seconds past 2^31 reads as 2^31, as RFC 9111 §1.2.2 reads delta-seconds too large to represent" |

### §2 Overview of Cache Operation

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Although caching is an entirely OPTIONAL feature of HTTP, it can be assumed that reusing a cached response is desirable and that such reuse is the default behavior when no requirement or local configuration prevents it." | OPTIONAL | Not applicable | Caching is left to the transport's cache, `URLCache` (D10). |

### §3 Storing Responses in Caches

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A cache MUST NOT store a response to a request unless:" | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §3.1 Storing Header and Trailer Fields

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Caches MUST include all received response header fields -- including unrecognized ones -- when storing a response; this assures that new HTTP header fields can be successfully deployed." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "This MAY be implemented by doing so before storage." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "Likewise, some fields' semantics require them to be removed before forwarding the message, and this MAY be implemented by doing so before storage; see Section 7.6.1 of [HTTP] for some examples." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "Header fields that are specific to the proxy that a cache uses when forwarding a request MUST NOT be stored, unless the cache incorporates the identity of the proxy into the cache key." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "Caches MAY either store trailer fields separate from header fields or discard them." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "Caches MUST NOT combine trailer fields with header fields." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §3.2 Updating Stored Header Fields

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "When doing so, the cache MUST add each header field in the provided response to the stored response, replacing field values that are already present, with the following exceptions:" | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "Caches in this situation MAY omit these header fields from updating stored responses on an exceptional basis but SHOULD limit such omission to those fields necessary to assure integrity of the stored response." | SHOULD, MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "Implementations MAY automatically omit such header fields from updates, even when the processing does not actually occur." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §3.3 Storing Incomplete Responses

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If the request method is GET, the response status code is 200 (OK), and the entire response header section has been received, a cache MAY store a response that is not complete (Section 6.1 of [HTTP]) provided that the stored response is recorded as being incomplete." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "Likewise, a 206 (Partial Content) response MAY be stored as if it were an incomplete 200 (OK) response." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "However, a cache MUST NOT store incomplete or partial-content responses if it does not support the Range and Content-Range header fields or if it does not understand the range units used in those fields." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "A cache MAY complete a stored incomplete response by making a subsequent range request (Section 14.2 of [HTTP]) and combining the successful response with the stored response, as defined in Section 3.4." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "A cache MUST NOT use an incomplete response to answer requests unless the response has been made complete, or the request is partial and specifies a range wholly within the incomplete response." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "A cache MUST NOT send a partial response to a client without explicitly marking it using the 206 (Partial Content) status code." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §3.4 Combining Partial Content

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A cache MAY combine these ranges into a single stored response, and reuse that response to satisfy later requests, if they all share the same strong validator and the cache complies with the client requirements in Section 15.3.7.3 of [HTTP]." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "When combining the new response with one or more stored responses, a cache MUST update the stored response header fields using the header fields provided in the new response, as per Section 3.2." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §3.5 Storing Responses to Authenticated Requests

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A shared cache MUST NOT use a cached response to a request with an Authorization header field (Section 11.6.2 of [HTTP]) to satisfy any subsequent request unless the response contains a Cache-Control field with a response directive (Section 5.2.2) that allows it to be stored by a shared cache, and the cache conforms to the requirements of that directive for that response." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §4 Constructing Responses from Caches

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "When presented with a request, a cache MUST NOT reuse a stored response unless:" | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "When a stored response is used to satisfy a request without validation, a cache MUST generate an Age header field (Section 5.1), replacing any present in the response with a value equal to the stored response's current_age; see Section 4.2.3." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "A cache MUST write through requests with methods that are unsafe (Section 9.2.1 of [HTTP]) to the origin server; i.e., a cache is not allowed to generate a reply to such a request before having forwarded the request and having received a corresponding response." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "When more than one suitable response is stored, a cache MUST use the most recent one (as determined by the Date header field)." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "A cache without a clock (Section 5.6.7 of [HTTP]) MUST revalidate stored responses upon every use." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §4.1 Calculating Cache Keys with the Vary Header Field

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "When a cache receives a request that can be satisfied by a stored response and that stored response contains a Vary header field (Section 12.5.5 of [HTTP]), the cache MUST NOT use that stored response without revalidation unless all the presented request header fields nominated by that Vary field value match those fields in the original request (i.e., the request that caused the cached response to be stored)." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "When a nominated request header field has a known mechanism for ranking preference (e.g., qvalues on Accept and similar request header fields), that mechanism MAY be used to choose a preferred response." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "When a cache has multiple stored responses for a target URI and one or more omits the Vary header field, the cache SHOULD choose the most recent (see Section 4.2.3) stored response with a valid Vary field value." | SHOULD | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §4.2 Freshness

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Although all date formats are specified to be case-sensitive, a cache recipient SHOULD match the field value case-insensitively." | SHOULD | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "If a cache recipient's internal implementation of time has less resolution than the value of an HTTP-date, the recipient MUST internally represent a parsed Expires date as the nearest time equal to or earlier than the received value." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "A cache recipient MUST NOT allow local time zones to influence the calculation or comparison of an age or expiration time." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "A cache recipient SHOULD consider a date with a zone abbreviation other than "GMT" to be invalid for calculating expiration." | SHOULD | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §4.2.2 Calculating Heuristic Freshness

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Since origin servers do not always provide explicit expiration times, a cache MAY assign a heuristic expiration time when an explicit time is not specified, employing algorithms that use other field values (such as the Last-Modified time) to estimate a plausible expiration time." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). ``HTTPTypes/HTTPResponse/Status/isHeuristicallyCacheable`` names the statuses a cache may assign one to. |
| "A cache MUST NOT use heuristics to determine freshness when an explicit expiration time is present in the stored response." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §4.2.3 Calculating Age

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A cache MUST interpret this value relative to the time the request was initiated, not the time that the response was received." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "The corrected_age_value MAY be used as the corrected_initial_age." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §4.2.4 Serving Stale Responses

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A cache MUST NOT generate a stale response if it is prohibited by an explicit in-protocol directive (e.g., by a no-cache response directive, a must-revalidate response directive, or an applicable s-maxage or proxy-revalidate response directive; see Section 5.2.2)." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "A cache MUST NOT generate a stale response unless it is disconnected or doing so is explicitly permitted by the client or origin server (e.g., by the max-stale request directive in Section 5.2.1, extension directives such as those defined in [RFC5861], or configuration in accordance with an out-of-band contract)." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §4.3.1 Sending a Validation Request

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "MUST send the relevant entity tags (using If-Match, If-None-Match, or If-Range) if the entity tags were provided in the stored response(s) being validated." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "SHOULD send the Last-Modified value (using If-Modified-Since) if the request is not for a subrange, a single stored response is being validated, and that response contains a Last-Modified value." | SHOULD | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "MAY send the Last-Modified value (using If-Unmodified-Since or If-Range) if the request is for a subrange, a single stored response is being validated, and that response contains only a Last-Modified value (not an entity tag)." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §4.3.2 Handling a Received Validation Request

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If a cache receives a request that can be satisfied by reusing a stored 200 (OK) or 206 (Partial Content) response, as per Section 4, the cache SHOULD evaluate any applicable conditional header field preconditions received in that request with respect to the corresponding validators contained within the stored response." | SHOULD | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "A cache MUST NOT evaluate conditional header fields that only apply to an origin server, occur in a request with semantics that cannot be satisfied with a cached response, or occur in a request with a target resource for which it has no stored responses; such preconditions are likely intended for some other (inbound) server." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "If a request contains an If-Modified-Since header field and the Last-Modified header field is not present in a stored response, a cache SHOULD use the stored response's Date field value (or, if no Date field is present, the time that the stored response was received) to evaluate the conditional." | SHOULD | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "When a cache decides to forward a request to revalidate its own stored responses for a request that contains an If-None-Match list of entity tags, the cache MAY combine the received list with a list of entity tags from its own stored set of responses (fresh or stale) and send the union of the two lists as a replacement If-None-Match header field value in the forwarded request." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "If a stored response contains only partial content, the cache MUST NOT include its entity tag in the union unless the request is for a range that would be fully satisfied by that partial stored response." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "If the response to the forwarded request is 304 (Not Modified) and has an ETag field value with an entity tag that is not in the client's list, the cache MUST generate a 200 (OK) response for the client by reusing its corresponding stored response, as updated by the 304 response metadata (Section 4.3.4)." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §4.3.3 Handling a Validation Response

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Instead, the cache MUST use the full response to satisfy the request." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "The cache MAY store such a full response, subject to its constraints (see Section 3)." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §4.3.4 Freshening Stored Responses upon Validation

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If none of the initial set contains at least one of the same strong validators, then the cache MUST NOT use the new response to update any stored responses." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "For each stored response identified, the cache MUST update its header fields with the header fields provided in the 304 (Not Modified) response, as per Section 3.2." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §4.3.5 Freshening Responses with HEAD

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "When a cache makes an inbound HEAD request for a target URI and receives a 200 (OK) response, the cache SHOULD update or invalidate each of its stored GET responses that could have been chosen for that request (see Section 4.1)." | SHOULD | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "For each of the stored responses that could have been chosen, if the stored response and HEAD response have matching values for any received validator fields (ETag and Last-Modified) and, if the HEAD response has a Content-Length header field, the value of Content-Length matches that of the stored response, the cache SHOULD update the stored response as described below; otherwise, the cache SHOULD consider the stored response to be stale." | SHOULD | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "If a cache updates a stored response with the metadata provided in a HEAD response, the cache MUST use the header fields provided in the HEAD response to update the stored response (see Section 3.2)." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §4.4 Invalidating Stored Responses

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A cache MUST invalidate the target URI (Section 7.1 of [HTTP]) when it receives a non-error status code in response to an unsafe request method (including methods whose safety is unknown)." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "A cache MAY invalidate other URIs when it receives a non-error status code in response to an unsafe request method (including methods whose safety is unknown)." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "However, a cache MUST NOT trigger an invalidation under these conditions if the origin (Section 4.3.1 of [HTTP]) of the URI to be invalidated differs from that of the target URI (Section 7.1 of [HTTP])." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §5.1 Age

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Age = delta-seconds` | ABNF | Implemented | ``Age``, read with `HeaderFields/Parsing/DeltaSeconds.swift` and sent in decimal. `AgeTests.swift`: "A response's Age field reads through the client as its seconds"; `AgeTests.swift`: "Delta-seconds parses as written, leading zeros and surrounding spaces and tabs ignored"; `AgeTests.swift`: "A first member that isn't delta-seconds, or no member at all, throws MalformedAge"; `AgePropertyTests.swift`: "Any age through 2^31 serializes and parses back to itself" |
| "Although it is defined as a singleton header field, a cache encountering a message with a list-based Age field value SHOULD use the first member of the field value, discarding subsequent ones." | SHOULD | Implemented | The client is no cache, but ``Age`` reads a list as the clause has a cache read one: its first member, whatever follows the first comma, so a field on two lines reads as its first line. `AgeTests.swift`: "A list reads as its first member, the rest discarded unread (RFC 9111 §5.1)"; `AgeTests.swift`: "An Age field on two lines reads as the first line"; `AgePropertyTests.swift`: "A list of members parses as the reference reads its first member" |
| "If the field value (after discarding additional members, as per above) is invalid (e.g., it contains something other than a non-negative integer), a cache SHOULD ignore the field." | SHOULD | Not applicable | Cache only; caching is left to the transport's cache (D10). ``Age`` throws ``MalformedAge`` for such a value, which its documentation has a caller treat as no `Age`. `AgeTests.swift`: "A first member that isn't delta-seconds, or no member at all, throws MalformedAge"; `AgeTests.swift`: "An Age field on two lines whose first is malformed throws MalformedAge" |

### §5.2 Cache-Control

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A proxy, whether or not it implements a cache, MUST pass cache directives through in forwarded messages, regardless of their significance to that application, since the directives might apply to all recipients along the request/response chain." | MUST | Not applicable | Proxy or intermediary only. |
| `Cache-Control = #cache-directive` | ABNF | Implemented | ``CacheControl``, read in RFC 9110 §5.6.1.2's recipient list form. `CacheControlTests.swift`: "max-age=60, must-revalidate parses to those two directives, in order"; `CacheControlTests.swift`: "A value with no directives is the empty list"; `CacheControlTests.swift`: "A Cache-Control field on two lines reads as one list"; `CacheControlPropertyTests.swift`: "Any list of directives serializes and parses back to the same directives, and serializes the same way again" |
| `cache-directive = token [ "=" ( token / quoted-string ) ]` | ABNF | Implemented | ``CacheControl/Directive``, a name compared case-insensitively and an argument in either form. `CacheControlTests.swift`: "Every request directive of RFC 9111 §5.2.1 parses to its case"; `CacheControlTests.swift`: "Every response directive of RFC 9111 §5.2.2 parses to its case"; `CacheControlTests.swift`: "Unknown directives, with no argument or one in either form, survive a round trip as written"; `CacheControlTests.swift`: "A value that breaks the list grammar throws MalformedCacheControl"; `CacheControlPropertyTests.swift`: "A directive spelled in any case, with its argument in either form and whitespace around it, parses to the directive" |

### §5.2.1 Request Directives

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "They are advisory; caches MAY implement them, but are not required to." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §5.2.1.1 max-age

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A sender MUST NOT generate the quoted-string form." | MUST NOT | Implemented | ``CacheControl/fieldValue`` sends delta-seconds in the token form, and a parsed `max-age="5"` is sent back as `max-age=5`; an ``CacheControl/Extension`` can't be built with a defined name and an argument its case would read. `CacheControlTests.swift`: "Each directive serializes in lowercase, delta-seconds as a token, field names quoted, joined by a comma and a space"; `CacheControlTests.swift`: "Delta-seconds in the quoted-string form parses as in the token form"; `CacheControlTests.swift`: "An extension that is a directive with a case throws MalformedCacheControl" |

### §5.2.1.2 max-stale

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A sender MUST NOT generate the quoted-string form." | MUST NOT | Implemented | ``CacheControl/fieldValue`` sends delta-seconds in the token form, and a parsed `max-age="5"` is sent back as `max-age=5`; an ``CacheControl/Extension`` can't be built with a defined name and an argument its case would read. `CacheControlTests.swift`: "Each directive serializes in lowercase, delta-seconds as a token, field names quoted, joined by a comma and a space"; `CacheControlTests.swift`: "Delta-seconds in the quoted-string form parses as in the token form"; `CacheControlTests.swift`: "An extension that is a directive with a case throws MalformedCacheControl" |

### §5.2.1.3 min-fresh

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A sender MUST NOT generate the quoted-string form." | MUST NOT | Implemented | ``CacheControl/fieldValue`` sends delta-seconds in the token form, and a parsed `max-age="5"` is sent back as `max-age=5`; an ``CacheControl/Extension`` can't be built with a defined name and an argument its case would read. `CacheControlTests.swift`: "Each directive serializes in lowercase, delta-seconds as a token, field names quoted, joined by a comma and a space"; `CacheControlTests.swift`: "Delta-seconds in the quoted-string form parses as in the token form"; `CacheControlTests.swift`: "An extension that is a directive with a case throws MalformedCacheControl" |

### §5.2.1.5 no-store

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The no-store request directive indicates that a cache MUST NOT store any part of either this request or any response to it." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| ""MUST NOT store" in this context means that the cache MUST NOT intentionally store the information in non-volatile storage and MUST make a best-effort attempt to remove the information from volatile storage as promptly as possible after forwarding it." | MUST NOT, MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §5.2.1.7 only-if-cached

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Caches that honor this request directive SHOULD, upon receiving it, respond with either a stored response consistent with the other constraints of the request or a 504 (Gateway Timeout) status code." | SHOULD | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §5.2.2 Response Directives

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A cache MUST obey the Cache-Control directives defined in this section." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §5.2.2.1 max-age

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A sender MUST NOT generate the quoted-string form." | MUST NOT | Implemented | ``CacheControl/fieldValue`` sends delta-seconds in the token form, and a parsed `max-age="5"` is sent back as `max-age=5`; an ``CacheControl/Extension`` can't be built with a defined name and an argument its case would read. `CacheControlTests.swift`: "Each directive serializes in lowercase, delta-seconds as a token, field names quoted, joined by a comma and a space"; `CacheControlTests.swift`: "Delta-seconds in the quoted-string form parses as in the token form"; `CacheControlTests.swift`: "An extension that is a directive with a case throws MalformedCacheControl" |

### §5.2.2.2 must-revalidate

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The must-revalidate response directive indicates that once the response has become stale, a cache MUST NOT reuse that response to satisfy another request until it has been successfully validated by the origin, as defined by Section 4.3." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "In all circumstances, a cache MUST NOT ignore the must-revalidate directive; in particular, if a cache is disconnected, the cache MUST generate an error response rather than reuse the stale response." | MUST NOT, MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "The generated status code SHOULD be 504 (Gateway Timeout) unless another error status code is more applicable." | SHOULD | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §5.2.2.3 must-understand

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A response that contains the must-understand directive SHOULD also contain the no-store directive." | SHOULD | Not applicable | Server-only. |
| "When a cache that implements the must-understand directive receives a response that includes it, the cache SHOULD ignore the no-store directive if it understands and implements the status code's caching requirements." | SHOULD | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §5.2.2.4 no-cache

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The no-cache response directive, in its unqualified form (without an argument), indicates that the response MUST NOT be used to satisfy any other request without forwarding it for validation and receiving a successful response; see Section 4.3." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "The qualified form of the no-cache response directive, with an argument that lists one or more field names, indicates that a cache MAY use the response to satisfy a subsequent request, subject to any other restrictions on caching, if the listed header fields are excluded from the subsequent response or the subsequent response has been successfully revalidated with the origin server (updating or removing those fields)." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "A sender SHOULD NOT generate the token form (even if quoting appears not to be needed for single-entry lists)." | SHOULD NOT | Implemented | ``CacheControl/fieldValue`` sends field names in a quoted-string, even for one name, and a parsed token form is sent back quoted. `CacheControlTests.swift`: "Each directive serializes in lowercase, delta-seconds as a token, field names quoted, joined by a comma and a space"; `CacheControlTests.swift`: "A field name in the token form is a list of one" |

### §5.2.2.5 no-store

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The no-store response directive indicates that a cache MUST NOT store any part of either the immediate request or the response and MUST NOT use the response to satisfy any other request." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| ""MUST NOT store" in this context means that the cache MUST NOT intentionally store the information in non-volatile storage and MUST make a best-effort attempt to remove the information from volatile storage as promptly as possible after forwarding it." | MUST NOT, MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §5.2.2.6 no-transform

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The no-transform response directive indicates that an intermediary (regardless of whether it implements a cache) MUST NOT transform the content, as defined in Section 7.7 of [HTTP]." | MUST NOT | Not applicable | Proxy or intermediary only. |

### §5.2.2.7 private

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The unqualified private response directive indicates that a shared cache MUST NOT store the response (i.e., the response is intended for a single user)." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "It also indicates that a private cache MAY store the response, subject to the constraints defined in Section 3, even if the response would not otherwise be heuristically cacheable by a private cache." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "If a qualified private response directive is present, with an argument that lists one or more field names, then only the listed header fields are limited to a single user: a shared cache MUST NOT store the listed header fields if they are present in the original response but MAY store the remainder of the response message without those header fields, subject the constraints defined in Section 3." | MUST NOT, MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "A sender SHOULD NOT generate the token form (even if quoting appears not to be needed for single-entry lists)." | SHOULD NOT | Implemented | ``CacheControl/fieldValue`` sends field names in a quoted-string, even for one name, and a parsed token form is sent back quoted. `CacheControlTests.swift`: "Each directive serializes in lowercase, delta-seconds as a token, field names quoted, joined by a comma and a space"; `CacheControlTests.swift`: "A field name in the token form is a list of one" |

### §5.2.2.8 proxy-revalidate

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The proxy-revalidate response directive indicates that once the response has become stale, a shared cache MUST NOT reuse that response to satisfy another request until it has been successfully validated by the origin, as defined by Section 4.3." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §5.2.2.9 public

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The public response directive indicates that a cache MAY store the response even if it would otherwise be prohibited, subject to the constraints defined in Section 3." | MAY | Not applicable | Cache only; caching is left to the transport's cache (D10). |

### §5.2.2.10 s-maxage

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A shared cache MUST NOT reuse a stale response with s-maxage to satisfy another request until it has been successfully validated by the origin, as defined by Section 4.3." | MUST NOT | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "A sender MUST NOT generate the quoted-string form." | MUST NOT | Implemented | ``CacheControl/fieldValue`` sends delta-seconds in the token form, and a parsed `max-age="5"` is sent back as `max-age=5`; an ``CacheControl/Extension`` can't be built with a defined name and an argument its case would read. `CacheControlTests.swift`: "Each directive serializes in lowercase, delta-seconds as a token, field names quoted, joined by a comma and a space"; `CacheControlTests.swift`: "Delta-seconds in the quoted-string form parses as in the token form"; `CacheControlTests.swift`: "An extension that is a directive with a case throws MalformedCacheControl" |

### §5.2.3 Extension Directives

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A cache MUST ignore unrecognized cache directives." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). ``CacheControl`` keeps such a directive as an ``CacheControl/Directive/extension(_:)``, so a cache built on it can ignore it. |

### §5.2.4 Cache Directive Registry

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A registration MUST include the following fields:" | MUST | Not applicable | A requirement on registrations in the Hypertext Transfer Protocol (HTTP) Cache Directive Registry, not on implementations. |

### §5.3 Expires

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Expires = HTTP-date` | ABNF | Implemented | ``Expires``, read with `HeaderFields/Dates/HTTPDate.swift` in any of the three forms and sent as an IMF-fixdate. `ExpiresTests.swift`: "A response's Expires field reads through the client as its date"; `ExpiresTests.swift`: "Each of the three HTTP-date forms parses to the same instant"; `ExpiresTests.swift`: "A value that is no HTTP-date, 0 and -1 among them, throws MalformedHTTPDate"; `ExpiresPropertyTests.swift`: "Any instant in the years 0000 through 9999 serializes and parses back to its whole second" |
| "A cache recipient MUST interpret invalid date formats, especially the value "0", as representing a time in the past (i.e., "already expired")." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). ``Expires`` throws ``MalformedHTTPDate`` for an invalid date, `0` among them, and its documentation has a caller read the error as already expired. `ExpiresTests.swift`: "A response whose Expires is 0 throws MalformedHTTPDate through the client, which RFC 9111 §5.3 reads as already expired" |
| "If a response includes a Cache-Control header field with the max-age directive (Section 5.2.2.1), a recipient MUST ignore the Expires header field." | MUST | Not applicable | The client computes no freshness lifetime; freshness is the transport's cache's (D10). ``Expires``'s documentation tells a caller that computes one to read ``CacheControl/maxAge`` first and ignore `Expires` beside it. |
| "Likewise, if a response includes the s-maxage directive (Section 5.2.2.10), a shared cache recipient MUST ignore the Expires header field." | MUST | Not applicable | Cache only; caching is left to the transport's cache (D10). |
| "An origin server without a clock (Section 5.6.7 of [HTTP]) MUST NOT generate an Expires header field unless its value represents a fixed time in the past (always expired) or its value has been associated with the resource by a system with a clock." | MUST NOT | Not applicable | Origin server only. |

## RFC 9112

RFC 9112, HTTP/1.1: the message syntax a transport writes and reads on an HTTP/1.1 connection.
The client hands each transport an `HTTPRequest` and gets back an `HTTPResponse`, so the wire
format (start-lines, field lines, framing, transfer codings and connections) belongs to the
transport's stack (N3). A rule applies where the client can see its effect: what its fields can
carry, how a response's body length is announced
(`Sources/RESTService/Transport/HTTPResponse+BodyLength.swift`), and what a malformed, folded or
cut-off response becomes. The AsyncHTTPClient transport is tested against an HTTP/1.1 server. A
stubbed `URLSession` never reaches the wire, so a row whose test pins one transport says so.

### §1.2 Syntax Notation

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `BWS = <BWS, see [HTTP], Section 5.6.3>` | ABNF | Implemented | ``AuthenticationParameter`` reads BWS around `=` and drops it, as RFC 9110 §5.6.3 has it; in RFC 9112 the rule frames chunk extensions, which the transport's stack reads (N3). `AuthorizationTests.swift`: "Parameters parse in order, in either form, with BWS around = and empty elements skipped" |
| `OWS = <OWS, see [HTTP], Section 5.6.3>` | ABNF | Implemented | `HeaderFields/Parsing/OptionalWhitespace.swift`, as RFC 9110 §5.6.3 has it; in RFC 9112 the rule frames field lines, which the transport's stack reads (N3). `MediaTypeTests.swift`: "Spaces and tabs around each ; are optional whitespace" |
| `RWS = <RWS, see [HTTP], Section 5.6.3>` | ABNF | Not applicable | Used here only by obs-fold, which the transport's stack reads (N3). |
| `absolute-path = <absolute-path, see [HTTP], Section 4.1>` | ABNF | Not applicable | Used here only by origin-form, which the transport's stack writes from the request's URL (N3). |
| `field-name = <field-name, see [HTTP], Section 5.1>` | ABNF | Implemented | A request's fields are an `HTTPFields`, each named by a swift-http-types `HTTPField.Name`, which is nil for a name that isn't a token. `HTTPFieldNameTests.swift`: "A field name that isn't a token has no HTTPField.Name, so no request can carry it (RFC 9110 §5.1)" |
| `field-value = <field-value, see [HTTP], Section 5.5>` | ABNF | Implemented | swift-http-types legalizes a field value as the field is made, replacing each control character but HTAB with SP, so a request's field lines carry only field-content. `URLSessionTransportSpecConformanceTests.swift`: "A field value holding CR, LF or NUL is sent with each replaced by SP, so no field line is split or injected (RFC 9110 §5.5)"; `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A field value holding CR, LF or NUL is sent with each replaced by SP, so no field line is split or injected (RFC 9110 §5.5)" |
| `obs-text = <obs-text, see [HTTP], Section 5.6.4>` | ABNF | Not applicable | Used here only by reason-phrase, which the transport's stack reads (N3). |
| `quoted-string = <quoted-string, see [HTTP], Section 5.6.4>` | ABNF | Not applicable | Used here only by chunk-ext-val, which the transport's stack reads (N3). |
| `token = <token, see [HTTP], Section 5.6.2>` | ABNF | Implemented | Used here by method and chunk-ext-name. A method is a swift-http-types `HTTPRequest.Method`, whose initializer takes only a token; chunk extensions are the transport's stack (N3). `AllowTests.swift`: "Every tchar a token allows reads as part of a method"; `RESTServiceMethodTests.swift`: "An extension method reaches the server unchanged" |
| `transfer-coding = <transfer-coding, see [HTTP], Section 10.1.4>` | ABNF | Not applicable | Transfer codings are the transport's stack (N3). |
| `absolute-URI = <absolute-URI, see [URI], Section 4.3>` | ABNF | Not applicable | Used here only by absolute-form, which the transport's stack writes when it sends through a proxy (N3). |
| `authority = <authority, see [URI], Section 3.2>` | ABNF | Not applicable | Used here only by Host and authority-form, which the transport's stack writes (N3). |
| `uri-host = <host, see [URI], Section 3.2.2>` | ABNF | Not applicable | Used here only by Host and authority-form, which the transport's stack writes (N3). |
| `port = <port, see [URI], Section 3.2.3>` | ABNF | Not applicable | Used here only by Host and authority-form, which the transport's stack writes (N3). |
| `query = <query, see [URI], Section 3.4>` | ABNF | Not applicable | Used here only by origin-form, which the transport's stack writes from the request's URL (N3). |

### §2.1 Message Format

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `HTTP-message = start-line CRLF *( field-line CRLF ) CRLF [ message-body ]` | ABNF | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| `start-line = request-line / status-line` | ABNF | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |

### §2.2 Message Parsing

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A recipient MUST parse an HTTP message as a sequence of octets in an encoding that is a superset of US-ASCII [USASCII]." | MUST | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "Although the line terminator for the start-line and fields is the sequence CRLF, a recipient MAY recognize a single LF as a line terminator and ignore any preceding CR." | MAY | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "A sender MUST NOT generate a bare CR (a CR character not immediately followed by LF) within any protocol elements other than the content." | MUST NOT | Implemented | The client generates no bare CR: swift-http-types replaces each CR in a field value with SP as the field is made, and the start-line and framing are the transport's stack's. `URLSessionTransportSpecConformanceTests.swift`: "A field value holding CR, LF or NUL is sent with each replaced by SP, so no field line is split or injected (RFC 9110 §5.5)"; `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A field value holding CR, LF or NUL is sent with each replaced by SP, so no field line is split or injected (RFC 9110 §5.5)" |
| "A recipient of such a bare CR MUST consider that element to be invalid or replace each bare CR with SP before processing the element or forwarding the message." | MUST | Implemented | The URLSession transport reads a response's fields through swift-http-types, which replaces each CR with SP, and Apple's `HTTPURLResponse` leaves out a field holding a bare CR; AsyncHTTPClient's HTTP/1.1 parser considers the element invalid and rejects the message, which reaches the caller as `TransportFailure.other`. `URLSessionTransportSpecConformanceTests.swift`: "A response field value holding CR, LF or NUL reaches the caller with each replaced by SP, or not at all, and injects no field (RFC 9110 §5.5)"; `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A response field value holding CR, LF or NUL is rejected: the caller gets TransportFailure.other, never the value (RFC 9110 §5.5)" |
| "An HTTP/1.1 user agent MUST NOT preface or follow a request with an extra CRLF." | MUST NOT | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "If terminating the request message body with a line-ending is desired, then the user agent MUST count the terminating CRLF octets as part of the message body length." | MUST | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "In the interest of robustness, a server that is expecting to receive and parse a request-line SHOULD ignore at least one empty line (CRLF) received prior to the request-line." | SHOULD | Not applicable | Server-only. |
| "A sender MUST NOT send whitespace between the start-line and the first header field." | MUST NOT | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "A recipient that receives whitespace between the start-line and the first header field MUST either reject the message as invalid or consume each whitespace-preceded line without further processing of it (i.e., ignore the entire line, along with any subsequent lines preceded by whitespace, until a properly formed header field is received or the header section is terminated)." | MUST | Implemented | The transport's stack parses the header section. AsyncHTTPClient's HTTP/1.1 parser rejects the message, which reaches the caller as `TransportFailure.other`, so the line is never read as a field. The test pins the AsyncHTTPClient transport. `AsyncHTTPClientTransportMessageFramingTests.swift`: "A whitespace-preceded line between the status-line and the first field is rejected: the caller gets TransportFailure.other, never the line as a field (RFC 9112 §2.2)" |
| "When a server listening only for HTTP request messages, or processing what appears from the start-line to be an HTTP request message, receives a sequence of octets that does not match the HTTP-message grammar aside from the robustness exceptions listed above, the server SHOULD respond with a 400 (Bad Request) response and close the connection." | SHOULD | Not applicable | Server-only. |

### §2.3 HTTP Version

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `HTTP-version = HTTP-name "/" DIGIT "." DIGIT` | ABNF | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| `HTTP-name = %s"HTTP"` | ABNF | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "Intermediaries that process HTTP messages (i.e., all intermediaries other than those acting as tunnels) MUST send their own HTTP-version in forwarded messages, unless it is purposefully downgraded as a workaround for an upstream issue." | MUST | Not applicable | Proxy or intermediary only. |
| "A server MAY send an HTTP/1.0 response to an HTTP/1.1 request if it is known or suspected that the client incorrectly implements the HTTP specification and is incapable of correctly processing later version responses, such as when a client fails to parse the version number correctly or when an intermediary is known to blindly forward the HTTP-version even when it doesn't conform to the given minor version of the protocol." | MAY | Not applicable | Server-only. |
| "Such protocol downgrades SHOULD NOT be performed unless triggered by specific client attributes, such as when one or more of the request header fields (e.g., User-Agent) uniquely match the values sent by a client known to be in error." | SHOULD NOT | Not applicable | Server-only. |

### §3 Request Line

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `request-line = method SP request-target SP HTTP-version` | ABNF | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "Although the request-line grammar rule requires that each of the component elements be separated by a single SP octet, recipients MAY instead parse on whitespace-delimited word boundaries and, aside from the CRLF terminator, treat any form of whitespace as the SP separator while ignoring preceding or trailing whitespace; such whitespace includes one or more of the following octets: SP, HTAB, VT (%x0B), FF (%x0C), or bare CR." | MAY | Not applicable | Server-only. |
| "A server that receives a method longer than any that it implements SHOULD respond with a 501 (Not Implemented) status code." | SHOULD | Not applicable | Server-only. |
| "A server that receives a request-target longer than any URI it wishes to parse MUST respond with a 414 (URI Too Long) status code (see Section 15.5.15 of [HTTP])." | MUST | Not applicable | Server-only. |
| "It is RECOMMENDED that all HTTP senders and recipients support, at a minimum, request-line lengths of 8000 octets." | RECOMMENDED | Implemented | No length limit is set: each transport sends a target URI of 8000 octets, and so a request-line longer still, and gets its answer. `URLSessionTransportSpecConformanceTests.swift`: "A request whose target URI is 8000 octets is sent whole and answered (RFC 9110 §4.1)"; `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A request whose target URI is 8000 octets is sent whole and answered (RFC 9110 §4.1)" |

### §3.1 Method

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `method = token` | ABNF | Implemented | A method is a swift-http-types `HTTPRequest.Method`, whose initializer takes only a token. `AllowTests.swift`: "Every tchar a token allows reads as part of a method"; `RESTServiceMethodTests.swift`: "An extension method reaches the server unchanged" |

### §3.2 Request Target

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `request-target = origin-form / absolute-form / authority-form / asterisk-form` | ABNF | Not applicable | The transport's stack writes the request-target from the request's URL (N3). |
| "Recipients of an invalid request-line SHOULD respond with either a 400 (Bad Request) error or a 301 (Moved Permanently) redirect with the request-target properly encoded." | SHOULD | Not applicable | Server-only. |
| "A recipient SHOULD NOT attempt to autocorrect and then process the request without a redirect, since the invalid request-line might be deliberately crafted to bypass security filters along the request chain." | SHOULD NOT | Not applicable | Server-only. |
| "A client MUST send a Host header field (Section 7.2 of [HTTP]) in all HTTP/1.1 request messages." | MUST | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "If the target URI includes an authority component, then a client MUST send a field value for Host that is identical to that authority component, excluding any userinfo subcomponent and its "@" delimiter (Section 4.2 of [HTTP])." | MUST | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "If the authority component is missing or undefined for the target URI, then a client MUST send a Host header field with an empty field value." | MUST | Implemented | The client sends no request whose target URI lacks an authority: a URL without a host throws ``RESTServiceError/invalidRequest`` before it is sent. `RESTServiceGetTests.swift`: "A URL without a scheme or host throws invalidRequest, and nothing is sent"; `RESTServiceConfigurationTests.swift`: "A relative URL resolved against a base URL with a scheme but no host throws invalidRequest and sends nothing" |
| "A server MUST respond with a 400 (Bad Request) status code to any HTTP/1.1 request message that lacks a Host header field and to any request message that contains more than one Host header field line or a Host header field with an invalid field value." | MUST | Not applicable | Server-only. |

### §3.2.1 origin-form

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `origin-form = absolute-path [ "?" query ]` | ABNF | Not applicable | The transport's stack writes the request-target from the request's URL (N3). |
| "When making a request directly to an origin server, other than a CONNECT or server-wide OPTIONS request (as detailed below), a client MUST send only the absolute path and query components of the target URI as the request-target." | MUST | Implemented | The transports send a request's path and query as its target, and neither its scheme, authority nor userinfo. The test pins the AsyncHTTPClient transport, whose server sees `/users?page=2` as the target of a request to an `http+unix` URL with userinfo. `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A request URL's userinfo is sent in neither the request target nor any field, and the request is answered (RFC 9110 §4.2.4)" |
| "If the target URI's path component is empty, the client MUST send "/" as the path within the origin-form of request-target." | MUST | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |

### §3.2.2 absolute-form

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "When making a request to a proxy, other than a CONNECT or server-wide OPTIONS request (as detailed below), a client MUST send the target URI in "absolute-form" as the request-target." | MUST | Not applicable | A proxy is configured on the caller's `URLSession` or `HTTPClient`, whose stack writes the absolute-form (N3). |
| `absolute-form = absolute-URI` | ABNF | Not applicable | A proxy is configured on the caller's `URLSession` or `HTTPClient`, whose stack writes the absolute-form (N3). |
| "A client MUST send a Host header field in an HTTP/1.1 request even if the request-target is in the absolute-form, since this allows the Host information to be forwarded through ancient HTTP/1.0 proxies that might not have implemented Host." | MUST | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "When a proxy receives a request with an absolute-form of request-target, the proxy MUST ignore the received Host header field (if any) and instead replace it with the host information of the request-target." | MUST | Not applicable | Proxy or intermediary only. |
| "A proxy that forwards such a request MUST generate a new Host field value based on the received request-target rather than forward the received Host field value." | MUST | Not applicable | Proxy or intermediary only. |
| "When an origin server receives a request with an absolute-form of request-target, the origin server MUST ignore the received Host header field (if any) and instead use the host information of the request-target." | MUST | Not applicable | Origin server only. |
| "A server MUST accept the absolute-form in requests even though most HTTP/1.1 clients will only send the absolute-form to a proxy." | MUST | Not applicable | Server-only. |

### §3.2.3 authority-form

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `authority-form = uri-host ":" port` | ABNF | Not applicable | Used only by CONNECT, which the client doesn't send (one throws ``RESTServiceError/invalidRequest``). |
| "When making a CONNECT request to establish a tunnel through one or more proxies, a client MUST send only the host and port of the tunnel destination as the request-target." | MUST | Implemented | The client sends no CONNECT: one throws ``RESTServiceError/invalidRequest`` before it reaches the transport. `RESTServiceMethodTests.swift`: "A request with the CONNECT method throws invalidRequest, and nothing is sent"; `RESTServiceTransportTests.swift`: "A CONNECT, and a TRACE with content, throw invalidRequest without reaching the transport" |

### §3.2.4 asterisk-form

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `asterisk-form = "*"` | ABNF | Not applicable | The client sends no server-wide OPTIONS: a request names a URL, no URL is `*`, and neither transport's stack writes the asterisk form (N3). |
| "When a client wishes to request OPTIONS for the server as a whole, as opposed to a specific named resource of that server, the client MUST send only "*" (%x2A) as the request-target." | MUST | Not applicable | The client sends no server-wide OPTIONS: a request names a URL, no URL is `*`, and neither transport's stack writes the asterisk form (N3). |
| "If a proxy receives an OPTIONS request with an absolute-form of request-target in which the URI has an empty path and no query component, then the last proxy on the request chain MUST send a request-target of "*" when it forwards the request to the indicated origin server." | MUST | Not applicable | Proxy or intermediary only. |

### §3.3 Reconstructing the Target URI

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A server that can uniquely identify an authority from the request context MAY use that identity as a default without this risk." | MAY | Not applicable | Server-only. |

### §4 Status Line

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The first line of a response message is the status-line, consisting of the protocol version, a space (SP), the status code, and another space and ending with an OPTIONAL textual phrase describing the status code." | OPTIONAL | Not applicable | Server-only. |
| `status-line = HTTP-version SP status-code SP [ reason-phrase ]` | ABNF | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "Although the status-line grammar rule requires that each of the component elements be separated by a single SP octet, recipients MAY instead parse on whitespace-delimited word boundaries and, aside from the line terminator, treat any form of whitespace as the SP separator while ignoring preceding or trailing whitespace; such whitespace includes one or more of the following octets: SP, HTAB, VT (%x0B), FF (%x0C), or bare CR." | MAY | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| `status-code = 3DIGIT` | ABNF | Not applicable | The transport's stack reads the status-line and hands the client the code (N3). |
| `reason-phrase = 1*( HTAB / SP / VCHAR / obs-text )` | ABNF | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "A client SHOULD ignore the reason-phrase content because it is not a reliable channel for information (it might be translated for a given locale, overwritten by intermediaries, or discarded when the message is forwarded via other versions of HTTP)." | SHOULD | Implemented | The client classifies a response by its status code alone, and swift-http-types compares statuses by code, so the reason phrase changes nothing. The tests pin the AsyncHTTPClient transport through the client. `AsyncHTTPClientTransportMessageFramingTests.swift`: "A 200 whose reason phrase is another status's, or empty, succeeds with its body (RFC 9112 §4)", "A 404 whose reason phrase is OK throws HTTPClientError.notFound carrying the body (RFC 9112 §4)", "A 503 with an empty reason phrase throws HTTPServerError.serviceUnavailable carrying the body (RFC 9112 §4)" |
| "A server MUST send the space that separates the status-code from the reason-phrase even when the reason-phrase is absent (i.e., the status-line would end with the space)." | MUST | Not applicable | Server-only. |

### §5 Field Syntax

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `field-line = field-name ":" OWS field-value OWS` | ABNF | Not applicable | The transport's stack writes and reads field lines (N3); what a field value may hold is RFC 9110 §5.5's rows. |

### §5.1 Field Line Parsing

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A server MUST reject, with a response status code of 400 (Bad Request), any received request message that contains whitespace between a header field name and colon." | MUST | Not applicable | Server-only. |
| "A proxy MUST remove any such whitespace from a response message before forwarding the message downstream." | MUST | Not applicable | Proxy or intermediary only. |

### §5.2 Obsolete Line Folding

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `obs-fold = OWS CRLF RWS` | ABNF | Not applicable | The transport's stack reads field lines, folded or not (N3). |
| "A sender MUST NOT generate a message that includes line folding (i.e., that has any field line value that contains a match to the obs-fold rule) unless the message is intended for packaging within the "message/http" media type." | MUST NOT | Implemented | swift-http-types replaces each CR and LF in a field value with SP as the field is made, so no request field holds the CRLF a fold needs. `URLSessionTransportSpecConformanceTests.swift`: "A field value holding CR, LF or NUL is sent with each replaced by SP, so no field line is split or injected (RFC 9110 §5.5)"; `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A field value holding CR, LF or NUL is sent with each replaced by SP, so no field line is split or injected (RFC 9110 §5.5)" |
| "A server that receives an obs-fold in a request message that is not within a "message/http" container MUST either reject the message by sending a 400 (Bad Request), preferably with a representation explaining that obsolete line folding is unacceptable, or replace each received obs-fold with one or more SP octets prior to interpreting the field value or forwarding the message downstream." | MUST | Not applicable | Server-only. |
| "A proxy or gateway that receives an obs-fold in a response message that is not within a "message/http" container MUST either discard the message and replace it with a 502 (Bad Gateway) response, preferably with a representation explaining that unacceptable line folding was received, or replace each received obs-fold with one or more SP octets prior to interpreting the field value or forwarding the message downstream." | MUST | Not applicable | Proxy or intermediary only. |
| "A user agent that receives an obs-fold in a response message that is not within a "message/http" container MUST replace each received obs-fold with one or more SP octets prior to interpreting the field value." | MUST | Deviates | The URLSession transport replaces each obs-fold with SP: swift-http-types legalizes the CR and LF of a folded value it reads. The AsyncHTTPClient transport rejects the response instead, since NIO's HTTP/1.1 parser (llhttp, with no lenient flag set) refuses obs-fold, and the caller gets `TransportFailure.other`. `URLSessionTransportSpecConformanceTests.swift`: "A response field value holding CR, LF or NUL reaches the caller with each replaced by SP, or not at all, and injects no field (RFC 9110 §5.5)"; `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A response field value holding CR, LF or NUL is rejected: the caller gets TransportFailure.other, never the value (RFC 9110 §5.5)". REST-114 |

### §6 Message Body

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `message-body = *OCTET` | ABNF | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |

### §6.1 Transfer-Encoding

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Transfer-Encoding = #transfer-coding` | ABNF | Not applicable | Transfer codings are the transport's stack (N3). |
| "A recipient MUST be able to parse the chunked transfer coding (Section 7.1) because it plays a crucial role in framing messages when the content size is not known in advance." | MUST | Implemented | AsyncHTTPClient decodes a chunked response before the transport hands its body on, and URLSession's stack does the same; a stubbed session can't send one, so the test pins the AsyncHTTPClient transport. `AsyncHTTPClientTransportContractTests.swift`: "A body the server writes in several parts comes back whole"; `AsyncHTTPClientTransportStreamingTests.swift`: "The answer arrives with the head, and each part of the body reaches the reader before the server writes the next" |
| "A sender MUST NOT apply the chunked transfer coding more than once to a message body (i.e., chunking an already chunked message is not allowed)." | MUST NOT | Not applicable | The client applies no transfer coding; framing a request body is the transport's stack (N3). |
| "If any transfer coding other than chunked is applied to a request's content, the sender MUST apply chunked as the final transfer coding to ensure that the message is properly framed." | MUST | Not applicable | The client applies no transfer coding; framing a request body is the transport's stack (N3). |
| "If any transfer coding other than chunked is applied to a response's content, the sender MUST either apply chunked as the final transfer coding or terminate the message by closing the connection." | MUST | Not applicable | Server-only. |
| "Any recipient along the request/response chain MAY decode the received transfer coding(s) or apply additional transfer coding(s) to the message body, assuming that corresponding changes are made to the Transfer-Encoding field value." | MAY | Not applicable | Transfer codings are the transport's stack (N3). |
| "Transfer-Encoding MAY be sent in a response to a HEAD request or in a 304 (Not Modified) response (Section 15.4.5 of [HTTP]) to a GET request, neither of which includes a message body, to indicate that the origin server would have applied a transfer coding to the message body if the request had been an unconditional GET." | MAY | Not applicable | Server-only. |
| "A server MUST NOT send a Transfer-Encoding header field in any response with a status code of 1xx (Informational) or 204 (No Content)." | MUST NOT | Not applicable | Server-only. |
| "A server MUST NOT send a Transfer-Encoding header field in any 2xx (Successful) response to a CONNECT request (Section 9.3.6 of [HTTP])." | MUST NOT | Not applicable | Server-only. |
| "A server that receives a request message with a transfer coding it does not understand SHOULD respond with 501 (Not Implemented)." | SHOULD | Not applicable | Server-only. |
| "A client MUST NOT send a request containing Transfer-Encoding unless it knows the server will handle HTTP/1.1 requests (or later minor revisions); such knowledge might be in the form of specific user configuration or by remembering the version of a prior received response." | MUST NOT | Not applicable | The client adds no Transfer-Encoding of its own; the transport's stack frames a request body (N3). |
| "A server MUST NOT send a response containing Transfer-Encoding unless the corresponding request indicates HTTP/1.1 (or later minor revisions)." | MUST NOT | Not applicable | Server-only. |
| "A server MAY reject a request that contains both Content-Length and Transfer-Encoding or process such a request in accordance with the Transfer-Encoding alone." | MAY | Not applicable | Server-only. |
| "Regardless, the server MUST close the connection after responding to such a request to avoid the potential attacks." | MUST | Not applicable | Server-only. |
| "A server or client that receives an HTTP/1.0 message containing a Transfer-Encoding header field MUST treat the message as if the framing is faulty, even if a Content-Length is present, and close the connection after processing the message." | MUST | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |

### §6.2 Content-Length

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A sender MUST NOT send a Content-Length header field in any message that contains a Transfer-Encoding header field." | MUST NOT | Not applicable | The client adds no Content-Length or Transfer-Encoding of its own; the transport's stack frames a request body (N3). |

### §6.3 Message Body Length

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A client MUST ignore any Content-Length or Transfer-Encoding header fields received in such a message." | MUST | Not applicable | The client sends no CONNECT (one throws ``RESTServiceError/invalidRequest``), so it receives no response to one. |
| "An intermediary that chooses to forward the message MUST first remove the received Content-Length field and process the Transfer-Encoding (as described below) prior to forwarding the message downstream." | MUST | Not applicable | Proxy or intermediary only. |
| "If a Transfer-Encoding header field is present in a request and the chunked transfer coding is not the final encoding, the message body length cannot be determined reliably; the server MUST respond with the 400 (Bad Request) status code and then close the connection." | MUST | Not applicable | Server-only. |
| "If a message is received without Transfer-Encoding and with an invalid Content-Length header field, then the message framing is invalid and the recipient MUST treat it as an unrecoverable error, unless the field value can be successfully parsed as a comma-separated list (Section 5.6.1 of [HTTP]), all values in the list are valid, and all values in the list are the same (in which case, the message is processed with that single value used as the Content-Length field value)." | MUST | Implemented | The transports' stacks frame a response; `Sources/RESTService/Transport/HTTPResponse+BodyLength.swift` only announces the length of a body they deliver, and announces none for an invalid Content-Length. AsyncHTTPClient's HTTP/1.1 parser treats a Content-Length that isn't digits, a list of differing values and two differing lines as an unrecoverable error, which reaches the caller as `TransportFailure.other`. It rejects a list or lines of one repeated value too, rather than reading the one value, which RFC 9110 §8.6 permits ("MAY either reject the message as invalid or replace that invalid field value with a single instance of the decimal value"). The tests pin the AsyncHTTPClient transport. `AsyncHTTPClientTransportMessageFramingTests.swift`: "A response with an invalid Content-Length is discarded and its connection closed: the caller gets TransportFailure.other and no response (RFC 9112 §6.3)", "A Content-Length of the same value repeated, as a list or as two lines, is rejected and its connection closed: the caller gets TransportFailure.other, as RFC 9110 §8.6 permits (RFC 9112 §6.3)"; `HTTPResponse+BodyLengthTests.swift`: "Differing values on two field lines announce no length", "A list holding differing values, or a value that isn't digits, announces no length" |
| "If the unrecoverable error is in a request message, the server MUST respond with a 400 (Bad Request) status code and then close the connection." | MUST | Not applicable | Server-only. |
| "If it is in a response message received by a proxy, the proxy MUST close the connection to the server, discard the received response, and send a 502 (Bad Gateway) response to the client." | MUST | Not applicable | Proxy or intermediary only. |
| "If it is in a response message received by a user agent, the user agent MUST close the connection to the server and discard the received response." | MUST | Implemented | AsyncHTTPClient closes the connection and discards the response, so the caller gets a ``RESTServiceError/transportFailed(_:request:)`` and no response. The test pins the AsyncHTTPClient transport. `AsyncHTTPClientTransportMessageFramingTests.swift`: "A response with an invalid Content-Length is discarded and its connection closed: the caller gets TransportFailure.other and no response (RFC 9112 §6.3)" |
| "If the sender closes the connection or the recipient times out before the indicated number of octets are received, the recipient MUST consider the message to be incomplete and close the connection." | MUST | Implemented | A response whose connection closes before its Content-Length or its last chunk arrives throws `TransportFailure.connectionLost` rather than handing on a short body. The tests pin the AsyncHTTPClient transport. `AsyncHTTPClientTransportFailureTests.swift`: "A connection the server closes partway through the response's body throws connectionLost"; `AsyncHTTPClientTransportStreamingTests.swift`: "A connection the server closes partway through the body throws connectionLost from reading it" |
| "Since there is no way to distinguish a successfully completed, close-delimited response message from a partially received message interrupted by network failure, a server SHOULD generate encoding or length-delimited messages whenever possible." | SHOULD | Not applicable | Server-only. |
| "A server MAY reject a request that contains a message body but not a Content-Length by responding with 411 (Length Required)." | MAY | Not applicable | Server-only. |
| "Unless a transfer coding other than chunked has been applied, a client that sends a request containing a message body SHOULD use a valid Content-Length header field if the message body length is known in advance, rather than the chunked transfer coding, since some existing services respond to chunked with a 411 (Length Required) status code even though they understand the chunked transfer coding." | SHOULD | Implemented | The transports send a body's known length as Content-Length: AsyncHTTPClient from the length the client hands it, URLSession on its own. The test pins the AsyncHTTPClient transport. `AsyncHTTPClientTransportStreamingTests.swift`: "A request body of known length reaches the server whole, with that Content-Length" |
| "A user agent that sends a request that contains a message body MUST send either a valid Content-Length header field or use the chunked transfer coding." | MUST | Implemented | A body of known length is sent with Content-Length, and one of unknown length in chunks. The tests pin the AsyncHTTPClient transport. `AsyncHTTPClientTransportStreamingTests.swift`: "A request body of known length reaches the server whole, with that Content-Length"; `AsyncHTTPClientTransportStreamingTests.swift`: "A request body read in parts reaches the server whole, in chunks when its length is unknown" |
| "A client MUST NOT use the chunked transfer coding unless it knows the server will handle HTTP/1.1 (or later) requests; such knowledge can be in the form of specific user configuration or by remembering the version of a prior received response." | MUST NOT | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "If the final response to the last request on a connection has been completely received and there remains additional data to read, a user agent MAY discard the remaining data or attempt to determine if that data belongs as part of the prior message body, which might be the case if the prior message's Content-Length value is incorrect." | MAY | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |
| "A client MUST NOT process, cache, or forward such extra data as a separate response, since such behavior would be vulnerable to cache poisoning." | MUST NOT | Not applicable | The transport's own HTTP stack (URLSession or AsyncHTTPClient) handles this; the client has no network stack of its own (N3). |

### §7.1 Chunked Transfer Coding

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The chunked transfer coding wraps content in order to transfer it as a series of chunks, each with its own size indicator, followed by an OPTIONAL trailer section containing trailer fields." | OPTIONAL | Not applicable | Transfer codings are the transport's stack (N3). |
| `chunked-body = *chunk last-chunk trailer-section CRLF` | ABNF | Not applicable | Transfer codings are the transport's stack (N3). |
| `chunk = chunk-size [ chunk-ext ] CRLF chunk-data CRLF` | ABNF | Not applicable | Transfer codings are the transport's stack (N3). |
| `chunk-size = 1*HEXDIG` | ABNF | Not applicable | Transfer codings are the transport's stack (N3). |
| `last-chunk = 1*("0") [ chunk-ext ] CRLF` | ABNF | Not applicable | Transfer codings are the transport's stack (N3). |
| `chunk-data = 1*OCTET` | ABNF | Not applicable | Transfer codings are the transport's stack (N3). |
| "A recipient MUST be able to parse and decode the chunked transfer coding." | MUST | Implemented | AsyncHTTPClient decodes a chunked response before the transport hands its body on, and URLSession's stack does the same; a stubbed session can't send one, so the test pins the AsyncHTTPClient transport. `AsyncHTTPClientTransportContractTests.swift`: "A body the server writes in several parts comes back whole"; `AsyncHTTPClientTransportStreamingTests.swift`: "The answer arrives with the head, and each part of the body reaches the reader before the server writes the next" |
| "Therefore, recipients MUST anticipate potentially large hexadecimal numerals and prevent parsing errors due to integer conversion overflows or precision loss due to integer representation." | MUST | Not applicable | Transfer codings are the transport's stack (N3). |
| "Their presence SHOULD be treated as an error." | SHOULD | Not applicable | Transfer codings are the transport's stack (N3). |

### §7.1.1 Chunk Extensions

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `chunk-ext = *( BWS ";" BWS chunk-ext-name [ BWS "=" BWS chunk-ext-val ] )` | ABNF | Not applicable | Transfer codings are the transport's stack (N3). |
| `chunk-ext-name = token` | ABNF | Not applicable | Transfer codings are the transport's stack (N3). |
| `chunk-ext-val = token / quoted-string` | ABNF | Not applicable | Transfer codings are the transport's stack (N3). |
| "A recipient MUST ignore unrecognized chunk extensions." | MUST | Not applicable | Transfer codings are the transport's stack (N3). |

### §7.1.2 Chunked Trailer Section

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `trailer-section = *( field-line CRLF )` | ABNF | Not applicable | Trailer sections are handled by the transports' stacks, and the client is handed header fields only (N3). |
| "A recipient that removes the chunked coding from a message MAY selectively retain or discard the received trailer fields." | MAY | Not applicable | Trailer sections are handled by the transports' stacks, and the client is handed header fields only (N3). |
| "A recipient that retains a received trailer field MUST either store/forward the trailer field separately from the received header fields or merge the received trailer field into the header section." | MUST | Not applicable | Trailer sections are handled by the transports' stacks, and the client is handed header fields only (N3). |
| "A recipient MUST NOT merge a received trailer field into the header section unless its corresponding header field definition explicitly permits and instructs how the trailer field value can be safely merged." | MUST NOT | Not applicable | Trailer sections are handled by the transports' stacks, and the client is handed header fields only (N3). |

### §7.2 Transfer Codings for Compression

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The presence of parameters with any of these compression codings SHOULD be treated as an error." | SHOULD | Not applicable | Transfer codings are the transport's stack (N3). |

### §7.3 Transfer Coding Registry

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Registrations MUST include the following fields:" | MUST | Not applicable | A requirement on registrations in the HTTP Transfer Coding Registry, not on implementations. |
| "Names of transfer codings MUST NOT overlap with names of content codings (Section 8.4.1 of [HTTP]) unless the encoding transformation is identical, as is the case for the compression codings defined in Section 7.2." | MUST NOT | Not applicable | A requirement on registrations in the HTTP Transfer Coding Registry, not on implementations. |
| "Future registrations of transfer codings SHOULD NOT define parameters called "q" (case-insensitively) in order to avoid ambiguities." | SHOULD NOT | Not applicable | A requirement on registrations in the HTTP Transfer Coding Registry, not on implementations. |
| "Values to be added to this namespace require IETF Review (see Section 4.8 of [RFC8126]) and MUST conform to the purpose of transfer coding defined in this specification." | MUST | Not applicable | A requirement on registrations in the HTTP Transfer Coding Registry, not on implementations. |

### §7.4 Negotiating Transfer Codings

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A client MUST NOT send the chunked transfer coding name in TE; chunked is always acceptable for HTTP/1.1 recipients." | MUST NOT | Not applicable | TE and connection options are the transport's stack, and the client sends no TE of its own (N3). |
| "When multiple transfer codings are acceptable, the client MAY rank the codings by preference using a case-insensitive "q" parameter (similar to the qvalues used in content negotiation fields; see Section 12.4.2 of [HTTP])." | MAY | Not applicable | TE and connection options are the transport's stack, and the client sends no TE of its own (N3). |
| "Since the TE header field only applies to the immediate connection, a sender of TE MUST also send a "TE" connection option within the Connection header field (Section 7.6.1 of [HTTP]) in order to prevent the TE header field from being forwarded by intermediaries that do not support its semantics." | MUST | Not applicable | TE and connection options are the transport's stack, and the client sends no TE of its own (N3). |

### §8 Handling Incomplete Messages

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A server that receives an incomplete request message, usually due to a canceled request or a triggered timeout exception, MAY send an error response prior to closing the connection." | MAY | Not applicable | Server-only. |
| "A client that receives an incomplete response message, which can occur when a connection is closed prematurely or when decoding a supposedly chunked transfer coding fails, MUST record the message as incomplete." | MUST | Implemented | A response whose connection closes before its Content-Length or its last chunk arrives throws `TransportFailure.connectionLost` rather than handing on a short body. The tests pin the AsyncHTTPClient transport. `AsyncHTTPClientTransportFailureTests.swift`: "A connection the server closes partway through the response's body throws connectionLost"; `AsyncHTTPClientTransportStreamingTests.swift`: "A connection the server closes partway through the body throws connectionLost from reading it" |

### §9.2 Associating a Response to a Request

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A client that has more than one outstanding request on a connection MUST maintain a list of outstanding requests in the order sent and MUST associate each received response message on that connection to the first outstanding request that has not yet received a final (non-1xx) response." | MUST | Not applicable | Connection management is the transport's stack (N3). |
| "If a client receives data on a connection that doesn't have outstanding requests, the client MUST NOT consider that data to be a valid response; the client SHOULD close the connection, since message delimitation is now ambiguous, unless the data consists only of one or more CRLF (which can be discarded per Section 2.2)." | MUST NOT, SHOULD | Not applicable | Connection management is the transport's stack (N3). |

### §9.3 Persistence

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "HTTP implementations SHOULD support persistent connections." | SHOULD | Not applicable | Connection management is the transport's stack (N3). |
| "A client that does not support persistent connections MUST send the "close" connection option in every request message." | MUST | Not applicable | Connection management is the transport's stack (N3). |
| "A server that does not support persistent connections MUST send the "close" connection option in every response message that does not have a 1xx (Informational) status code." | MUST | Not applicable | Server-only. |
| "A client MAY send additional requests on a persistent connection until it sends or receives a "close" connection option or receives an HTTP/1.0 response without a "keep-alive" connection option." | MAY | Not applicable | Connection management is the transport's stack (N3). |
| "A server MUST read the entire request message body or close the connection after sending its response; otherwise, the remaining data on a persistent connection would be misinterpreted as the next request." | MUST | Not applicable | Server-only. |
| "Likewise, a client MUST read the entire response message body if it intends to reuse the same connection for a subsequent request." | MUST | Implemented | A response body the caller stops reading before its end isn't drained for reuse: its connection is closed. The tests pin the AsyncHTTPClient transport. `AsyncHTTPClientTransportStreamingTests.swift`: "Releasing the body before its end closes the connection"; `AsyncHTTPClientTransportStreamingTests.swift`: "Cancelling the task reading the body closes the connection, and throws CancellationError" |
| "A proxy server MUST NOT maintain a persistent connection with an HTTP/1.0 client (see Appendix C.2.2 for information and discussion of the problems with the Keep-Alive header field implemented by many HTTP/1.0 clients)." | MUST NOT | Not applicable | Proxy or intermediary only. |

### §9.3.2 Pipelining

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A client that supports persistent connections MAY "pipeline" its requests (i.e., send multiple requests without waiting for each response)." | MAY | Not applicable | Connection management is the transport's stack (N3). |
| "A server MAY process a sequence of pipelined requests in parallel if they all have safe methods (Section 9.2.1 of [HTTP]), but it MUST send the corresponding responses in the same order that the requests were received." | MUST, MAY | Not applicable | Server-only. |
| "A client that pipelines requests SHOULD retry unanswered requests if the connection closes before it receives all of the corresponding responses." | SHOULD | Not applicable | Connection management is the transport's stack (N3). |
| "When retrying pipelined requests after a failed connection (a connection not explicitly closed by the server in its last complete response), a client MUST NOT pipeline immediately after connection establishment, since the first remaining request in the prior pipeline might have caused an error response that can be lost again if multiple requests are sent on a prematurely closed connection (see the TCP reset problem described in Section 9.6)." | MUST NOT | Not applicable | Connection management is the transport's stack (N3). |
| "A user agent SHOULD NOT pipeline requests after a non-idempotent method, until the final response status code for that method has been received, unless the user agent has a means to detect and recover from partial failure conditions involving the pipelined sequence." | SHOULD NOT | Not applicable | Connection management is the transport's stack (N3). |
| "An intermediary that receives pipelined requests MAY pipeline those requests when forwarding them inbound, since it can rely on the outbound user agent(s) to determine what requests can be safely pipelined." | MAY | Not applicable | Proxy or intermediary only. |
| "If the inbound connection fails before receiving a response, the pipelining intermediary MAY attempt to retry a sequence of requests that have yet to receive a response if the requests all have idempotent methods; otherwise, the pipelining intermediary SHOULD forward any received responses and then close the corresponding outbound connection(s) so that the outbound user agent(s) can recover accordingly." | SHOULD, MAY | Not applicable | Proxy or intermediary only. |

### §9.5 Failures and Timeouts

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A client or server that wishes to time out SHOULD issue a graceful close on the connection." | SHOULD | Not applicable | Connection management is the transport's stack (N3). |
| "Implementations SHOULD constantly monitor open connections for a received closure signal and respond to it as appropriate, since prompt closure of both sides of a connection enables allocated system resources to be reclaimed." | SHOULD | Not applicable | Connection management is the transport's stack (N3). |
| "A client, server, or proxy MAY close the transport connection at any time." | MAY | Not applicable | Connection management is the transport's stack (N3). |
| "A server SHOULD sustain persistent connections, when possible, and allow the underlying transport's flow-control mechanisms to resolve temporary overloads rather than terminate connections with the expectation that clients will retry." | SHOULD | Not applicable | Server-only. |
| "A client sending a message body SHOULD monitor the network connection for an error response while it is transmitting the request." | SHOULD | Not applicable | Connection management is the transport's stack (N3). |
| "If the client sees a response that indicates the server does not wish to receive the message body and is closing the connection, the client SHOULD immediately cease transmitting the body and close its side of the connection." | SHOULD | Not applicable | Connection management is the transport's stack (N3). |

### §9.6 Tear-down

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A sender SHOULD send a Connection header field (Section 7.6.1 of [HTTP]) containing the "close" connection option when it intends to close a connection." | SHOULD | Not applicable | Connection management is the transport's stack (N3). |
| "A client that sends a "close" connection option MUST NOT send further requests on that connection (after the one containing the "close") and MUST close the connection after reading the final response message corresponding to this request." | MUST NOT, MUST | Not applicable | Connection management is the transport's stack (N3). |
| "A server that receives a "close" connection option MUST initiate closure of the connection (see below) after it sends the final response to the request that contained the "close" connection option." | MUST | Not applicable | Server-only. |
| "The server SHOULD send a "close" connection option in its final response on that connection." | SHOULD | Not applicable | Server-only. |
| "The server MUST NOT process any further requests received on that connection." | MUST NOT | Not applicable | Server-only. |
| "A server that sends a "close" connection option MUST initiate closure of the connection (see below) after it sends the response containing the "close" connection option." | MUST | Not applicable | Server-only. |
| "The server MUST NOT process any further requests received on that connection." | MUST NOT | Not applicable | Server-only. |
| "A client that receives a "close" connection option MUST cease sending requests on that connection and close the connection after reading the response message containing the "close" connection option; if additional pipelined requests had been sent on the connection, the client SHOULD NOT assume that they will be processed by the server." | MUST, SHOULD NOT | Not applicable | Connection management is the transport's stack (N3). |

### §9.7 TLS Connection Initiation

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "All HTTP data MUST be sent as TLS "application data" but is otherwise treated like a normal connection for HTTP (including potential reuse as a persistent connection)." | MUST | Not applicable | TLS is the transport's stack, configured on the caller's `URLSession` or `HTTPClient` (N3). |

### §9.8 TLS Connection Closure

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "When encountering an incomplete close, a client SHOULD treat as completed all requests for which it has received either" | SHOULD | Not applicable | TLS is the transport's stack, configured on the caller's `URLSession` or `HTTPClient` (N3). |
| "A client detecting an incomplete close SHOULD recover gracefully." | SHOULD | Not applicable | TLS is the transport's stack, configured on the caller's `URLSession` or `HTTPClient` (N3). |
| "Clients MUST send a closure alert before closing the connection." | MUST | Not applicable | TLS is the transport's stack, configured on the caller's `URLSession` or `HTTPClient` (N3). |
| "Clients that do not expect to receive any more data MAY choose not to wait for the server's closure alert and simply close the connection, thus generating an incomplete close on the server side." | MAY | Not applicable | TLS is the transport's stack, configured on the caller's `URLSession` or `HTTPClient` (N3). |
| "Servers SHOULD be prepared to receive an incomplete close from the client, since the client can often locate the end of server data." | SHOULD | Not applicable | Server-only. |
| "Servers MUST attempt to initiate an exchange of closure alerts with the client before closing the connection." | MUST | Not applicable | Server-only. |
| "Servers MAY close the connection after sending the closure alert, thus generating an incomplete close on the client side." | MAY | Not applicable | Server-only. |

### §10.1 Media Type message/http

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A recipient of "message/http" data MUST replace any obsolete line folding with one or more SP characters when the message is consumed." | MUST | Not applicable | The client reads no `message/http` content; a body is the caller's bytes (D7). |

## RFC 3986

RFC 3986, URI Generic Syntax, as the client reads and resolves URI references: a request's URL
against ``RESTServiceConfiguration/baseURL``, and the targets of ``Location`` and ``WebLinks``
against the URL a response came from (`Sources/RESTService/Extensions/URL+URIReference.swift`).
Content-Location has no typed value yet (REST-94). The client also compares URIs, by origin, to
decide which header fields a request or a redirect keeps (`Sources/RESTService/Client/Origin.swift`),
and ``Pages`` compares the URLs of the pages it reads to find a cycle. It produces no URI of its
own: a request is sent to the caller's URL, and a reference is kept as it was written.

RFC 3986 writes its requirements in lowercase and doesn't adopt RFC 2119's key words. Its rows
quote each sentence in which "must", "should", "may", "required", "shall" or "optional" binds or
permits an implementation, a parser, a URI producer or a URI scheme. A sentence where the word only
describes (a domain name's ownership "may change") or speaks to the reader ("we must invert that
relation") is left out. Its Kind is the word in capitals. The grammar is quoted from §§2 to 4,
where Appendix A collects it.

### §2.1 Percent-Encoding

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `pct-encoded = "%" HEXDIG HEXDIG` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``, which keep each triplet as written. `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written"; `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation" |
| "For consistency, URI producers and normalizers should use uppercase hexadecimal digits for all percent-encodings." | SHOULD | Not applicable | The client writes no percent-encoding: it sends the caller's URL and keeps a reference as it was written. Where it normalizes, for an origin, see §6.2.2.1. |

### §2.2 Reserved Characters

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `reserved = gen-delims / sub-delims` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written" |
| `gen-delims = ":" / "/" / "?" / "#" / "[" / "]" / "@"` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written"; `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation" |
| `sub-delims = "!" / "$" / "&" / "'" / "(" / ")" / "*" / "+" / "," / ";" / "="` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written" |
| "If data for a URI component would conflict with a reserved character's purpose as a delimiter, then the conflicting data must be percent-encoded before the URI is formed." | MUST | Not applicable | Binds the producer of a URI; the client forms none of its own. |
| "Only the most common subcomponents are defined by this specification; other subcomponents may be defined by a URI scheme's specification, or by the implementation-specific syntax of a URI's dereferencing algorithm, provided that such subcomponents are delimited by characters in the reserved set allowed within that component." | MAY | Not applicable | Binds the authors of URI scheme specifications. |
| "URI producing applications should percent-encode data octets that correspond to characters in the reserved set unless these characters are specifically allowed by the URI scheme to represent data in that component." | SHOULD | Not applicable | Binds the producer of a URI; the client forms none of its own. |
| "If a reserved character is found in a URI component and no delimiting role is known for that character, then it must be interpreted as representing the data octet corresponding to that character's encoding in US-ASCII." | MUST | Implemented | ``Location`` and ``WebLinks`` keep a reserved character that delimits nothing as the character written, neither decoding nor encoding it. `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written" |

### §2.3 Unreserved Characters

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `unreserved = ALPHA / DIGIT / "-" / "." / "_" / "~"` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written"; `LocationTests.swift`: "RFC 3986 §5.4.2's abnormal examples resolve as it gives them" |
| "For consistency, percent-encoded octets in the ranges of ALPHA (%41-%5A and %61-%7A), DIGIT (%30-%39), hyphen (%2D), period (%2E), underscore (%5F), or tilde (%7E) should not be created by URI producers and, when found in a URI, should be decoded to their corresponding unreserved characters by URI normalizers." | SHOULD NOT, SHOULD | Implemented | The client creates no percent-encoding. As a normalizer it compares origins by the host Foundation decodes (`url.host`), so `%61pi.example.com` and `api.example.com` have one origin. `RESTServiceConfigurationTests.swift`: "A URL whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty has the base URL's origin and gets the configured header fields"; `RESTServiceRedirectTests.swift`: "A redirect whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty stays within the origin" |

### §2.4 When to Encode or Decode

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "When a URI is dereferenced, the components and subcomponents significant to the scheme-specific dereferencing process (if any) must be parsed and separated before the percent-encoded octets within those components can be safely decoded, as otherwise the data may be mistaken for component delimiters." | MUST, MAY | Not applicable | Dereferencing a URI is the transport's own HTTP stack; the client decodes no component (N3). |
| "Because the percent ("%") character serves as the indicator for percent-encoded octets, it must be percent-encoded as "%25" for that octet to be used as data within a URI." | MUST | Implemented | The client forms no URI; a reference whose `%` begins no triplet is refused rather than read as data. ``MalformedLocation``. `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation" |
| "Implementations must not percent-encode or decode the same string more than once, as decoding an already decoded string might lead to misinterpreting a percent data octet as the beginning of a percent-encoding, or vice versa in the case of percent-encoding an already percent-encoded string." | MUST NOT | Implemented | ``Location`` and ``WebLinks`` read a reference without encoding it (`encodingInvalidCharacters: false`) and keep its triplets. A request's URL, absolute or resolved against the base, passes through swift-http-types' `HTTPRequest(url:)` to each transport with its triplets (`%2F`, `%25`, `%20`, `%0D%0A`) neither decoded nor encoded again: AsyncHTTPClient sends them in the request target as written, and URLSession is handed a URL holding them as written. `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written"; `URLSessionTransportSpecConformanceTests.swift`: "A request URL's percent-encoded octets (%2F, %25, %20, %0D%0A) reach URLSession as written, in the path and the query, whether the URL is absolute or relative to the base (RFC 3986 §2.4, §7.2)"; `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A request URL's percent-encoded octets (%2F, %25, %20, %0D%0A) reach the server as written, in the path and the query, whether the URL is absolute or relative to the base (RFC 3986 §2.4, §7.2)" |

### §2.5 Identifying Data

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Likewise, a URI scheme may define components with additional encoding requirements that are applied prior to forming the component and producing the URI." | MAY | Not applicable | Binds the authors of URI scheme specifications. |
| "When a new URI scheme defines a component that represents textual data consisting of characters from the Universal Character Set [UCS], the data should first be encoded as octets according to the UTF-8 character encoding [STD63]; then only those octets that do not correspond to characters in the unreserved set should be percent-encoded." | SHOULD | Not applicable | Binds the authors of URI scheme specifications. |

### §3 Syntax Components

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `URI = scheme ":" hier-part [ "?" query ] [ "#" fragment ]` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them"; `LocationTests.swift`: "A relative reference against an http or https base, and a URI of another scheme without a host, still read" |
| `hier-part = "//" authority path-abempty / path-absolute / path-rootless / path-empty` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them"; `LocationTests.swift`: "A relative reference against an http or https base, and a URI of another scheme without a host, still read" |
| "The scheme and path components are required, though the path may be empty (no characters)." | REQUIRED, MAY | Implemented | A reference that resolves to no scheme throws, and a path may be empty. ``MalformedLocation``. `LocationTests.swift`: "A relative reference against a base URL with no scheme throws MalformedLocation"; `RESTServiceConfigurationTests.swift`: "A relative path resolves below a base URL with an empty path" |
| "When authority is present, the path must either be empty or begin with a slash ("/") character." | MUST | Implemented | Foundation's parser ends an authority at the first `/`, `?` or `#`, so the path after it is empty or begins with `/`. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them" |

### §3.1 Scheme

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `scheme = ALPHA *( ALPHA / DIGIT / "+" / "-" / "." )` | ABNF | Implemented | `URL+URIReference.swift` checks the scheme itself, as Foundation reads a colon after an invalid scheme as part of a path. `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation"; `LocationTests.swift`: "A relative reference against an http or https base, and a URI of another scheme without a host, still read" |
| "As such, the URI syntax is a federated and extensible naming system wherein each scheme's specification may further restrict the syntax and semantics of identifiers using that scheme." | MAY | Not applicable | Binds the authors of URI scheme specifications. |
| "Although schemes are case-insensitive, the canonical form is lowercase and documents that specify schemes must do so with lowercase letters." | MUST | Not applicable | Binds the authors of URI scheme specifications. |
| "An implementation should accept uppercase letters as equivalent to lowercase in scheme names (e.g., allow "HTTP" as well as "http") for the sake of robustness but should only produce lowercase scheme names for consistency." | SHOULD | Implemented | `URL+URIReference.swift` lowercases a scheme before checking it, so `HTTP` is `http`; the client produces no scheme of its own. `LocationTests.swift`: "A reference giving an http or https URL a userinfo throws MalformedLocation, as RFC 9110 §4.2.4 makes it an error"; `LocationTests.swift`: "An http or https reference with an empty host throws MalformedLocation, as RFC 9110 §4.2.1 and §4.2.2 say a recipient must reject it" |
| "URI scheme specifications must define their own syntax so that all strings matching their scheme-specific syntax will also match the <absolute-URI> grammar, as described in Section 4.3." | MUST | Not applicable | Binds the authors of URI scheme specifications. |
| "When presented with a URI that violates one or more scheme-specific restrictions, the scheme-specific resolution process should flag the reference as an error rather than ignore the unused parts; doing so reduces the number of equivalent URIs and helps detect abuses of the generic syntax, which might indicate that the URI has been constructed to mislead the user (Section 7.6)." | SHOULD | Implemented | ``Location`` and ``WebLinks`` throw for an `http` or `https` reference that breaks RFC 9110's rules for the scheme: an empty host or a userinfo. `LocationTests.swift`: "An http or https reference with an empty host throws MalformedLocation, as RFC 9110 §4.2.1 and §4.2.2 say a recipient must reject it"; `LocationTests.swift`: "A reference giving an http or https URL a userinfo throws MalformedLocation, as RFC 9110 §4.2.4 makes it an error" |

### §3.2 Authority

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `authority = [ userinfo "@" ] host [ ":" port ]` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it"; `LocationTests.swift`: "A userinfo is kept in another scheme's URL, and a relative reference keeps the base URL's" |
| "URI producers and normalizers should omit the ":" delimiter that separates host from port if the port component is empty." | SHOULD | Implemented | The client produces no URI. As a normalizer, it reads an empty port as none (Foundation's `url.port` is `nil`), so the origin takes the scheme's default port. `RESTServiceConfigurationTests.swift`: "A URL whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty has the base URL's origin and gets the configured header fields"; `RESTServiceRedirectTests.swift`: "A redirect whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty stays within the origin" |
| "If a URI contains an authority component, then the path component must either be empty or begin with a slash ("/") character." | MUST | Implemented | Foundation's parser ends an authority at the first `/`, `?` or `#`, so the path after it is empty or begins with `/`. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them" |

### §3.2.1 User Information

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `userinfo = *( unreserved / pct-encoded / sub-delims / ":" )` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`; an `http` or `https` reference with one throws (RFC 9110 §4.2.4). `LocationTests.swift`: "A userinfo is kept in another scheme's URL, and a relative reference keeps the base URL's"; `LocationTests.swift`: "A reference giving an http or https URL a userinfo throws MalformedLocation, as RFC 9110 §4.2.4 makes it an error" |
| "Applications should not render as clear text any data after the first colon (":") character found within a userinfo subcomponent unless the data after the colon is the empty string (indicating no password)." | SHOULD NOT | Implemented | The client renders a URL nowhere but its logs and error descriptions, which hold the host alone. `RESTServiceLoggingTests.swift`: "A request answered with a success logs one debug record, with its method and host alone"; `RESTServiceTransportTests.swift`: "A transport failure's description holds neither the URL's host, path nor query" |
| "Applications may choose to ignore or reject such data when it is received as part of a reference and should reject the storage of such data in unencrypted form." | MAY, SHOULD | Implemented | ``Location`` and ``WebLinks`` reject a userinfo in an `http` or `https` reference, and a request's userinfo is never sent; the client stores nothing. `LocationTests.swift`: "A reference giving an http or https URL a userinfo throws MalformedLocation, as RFC 9110 §4.2.4 makes it an error"; `URLSessionTransportSpecConformanceTests.swift`: "A request URL's userinfo is sent in neither the request target nor any field, and the request is answered (RFC 9110 §4.2.4)" |
| "Applications that render a URI for the sake of user feedback, such as in graphical hypertext browsing, should render userinfo in a way that is distinguished from the rest of a URI, when feasible." | SHOULD | Not applicable | The client renders nothing for a user (N4). |

### §3.2.2 Host

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `host = IP-literal / IPv4address / reg-name` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them"; `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it" |
| `IP-literal = "[" ( IPv6address / IPvFuture ) "]"` | ABNF | Implemented | `URL+URIReference.swift` checks what the brackets hold, as Foundation takes any characters there. `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it"; `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation" |
| `IPvFuture = "v" 1*HEXDIG "." 1*( unreserved / sub-delims / ":" )` | ABNF | Implemented | `URL+URIReference.swift`. `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it"; `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation" |
| `IPv6address = 6( h16 ":" ) ls32 / "::" 5( h16 ":" ) ls32 / [ h16 ] "::" 4( h16 ":" ) ls32 / [ *1( h16 ":" ) h16 ] "::" 3( h16 ":" ) ls32 / [ *2( h16 ":" ) h16 ] "::" 2( h16 ":" ) ls32 / [ *3( h16 ":" ) h16 ] "::" h16 ":" ls32 / [ *4( h16 ":" ) h16 ] "::" ls32 / [ *5( h16 ":" ) h16 ] "::" h16 / [ *6( h16 ":" ) h16 ] "::"` | ABNF | Implemented | `URL+URIReference.swift`, with the platform's `inet_pton` and a check of the IPv4 tail's octets. `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it"; `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation" |
| `h16 = 1*4HEXDIG` | ABNF | Implemented | `URL+URIReference.swift`. `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it"; `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation" |
| `ls32 = ( h16 ":" h16 ) / IPv4address` | ABNF | Implemented | `URL+URIReference.swift`. `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it" |
| `IPv4address = dec-octet "." dec-octet "." dec-octet "." dec-octet` | ABNF | Implemented | `URL+URIReference.swift`, in an IPv6 address's tail; as a host, through Foundation's parser. `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it" |
| `dec-octet = DIGIT / %x31-39 DIGIT / "1" 2DIGIT / "2" %x30-34 DIGIT / "25" %x30-35` | ABNF | Implemented | `URL+URIReference.swift` refuses a leading zero in an octet of an IPv6 address's IPv4 tail, which Apple's `inet_pton` allows. `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation" |
| `reg-name = *( unreserved / pct-encoded / sub-delims )` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them" |
| "In order to disambiguate the syntax, we apply the "first-match-wins" algorithm: If host matches the rule for IPv4address, then it should be considered an IPv4 address literal and not a reg-name." | SHOULD | Not applicable | Resolving a host to an address is the transport's own HTTP stack (N3). |
| "Although host is case-insensitive, producers and normalizers should use lowercase for registered names and hexadecimal addresses for the sake of uniformity, while only using uppercase letters for percent-encodings." | SHOULD | Implemented | The client produces no host; as a normalizer it lowercases a host before comparing origins (`Origin.swift`). `RESTServiceConfigurationTests.swift`: "An absolute URL to the base URL's origin, its default port written out and its host in capitals, gets the configured header fields"; `RESTServiceRedirectTests.swift`: "A redirect that writes out the default port, or the host in capitals, stays within the origin" |
| "In anticipation of future, as-yet-undefined IP literal address formats, an implementation may use an optional version flag to indicate such a format explicitly rather than rely on heuristic determination." | MAY, OPTIONAL | Implemented | An IPvFuture reads as a host. `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it" |
| "As such, implementations must not provide the version flag for the existing IPv4 and IPv6 literal address forms described below." | MUST NOT | Not applicable | Binds the producer of a URI; the client forms none of its own. |
| "If a URI containing an IP-literal that starts with "v" (case-insensitive), indicating that the version flag is present, is dereferenced by an application that does not know the meaning of that version flag, then the application should return an appropriate error for "address mechanism not supported"." | SHOULD | Not applicable | Dereferencing a URI is the transport's own HTTP stack (N3). |
| "Optionally, the least-significant two pieces may instead be represented in IPv4 address textual format." | MAY | Implemented | `URL+URIReference.swift`. `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it" |
| "A sequence of one or more consecutive zero-valued 16-bit pieces within the address may be elided, omitting all their digits and leaving exactly two consecutive colons in their place to mark the elision." | MAY | Implemented | `URL+URIReference.swift`. `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it"; `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation" |
| "A host identified by a registered name is a sequence of characters usually intended for lookup within a locally defined host or service name registry, though the URI's scheme-specific semantics may require that a specific registry (or fixed name table) be used instead." | MAY | Not applicable | Binds the authors of URI scheme specifications. |
| "The rightmost domain label of a fully qualified domain name in DNS may be followed by a single "." and should be if it is necessary to distinguish between the complete domain name and some local domain." | MAY, SHOULD | Not applicable | Binds the producer of a URI; the client forms none of its own. |
| "URI producers should use names that conform to the DNS syntax, even when use of DNS is not immediately apparent, and should limit these names to no more than 255 characters in length." | SHOULD | Not applicable | Binds the producer of a URI; the client forms none of its own. |
| "Non-ASCII characters must first be encoded according to UTF-8 [STD63], and then each octet of the corresponding UTF-8 sequence must be percent-encoded to be represented as URI characters." | MUST | Not applicable | Binds the producer of a URI; the client forms none of its own, and refuses a reference holding a non-ASCII character. |
| "URI producing applications must not use percent-encoding in host unless it is used to represent a UTF-8 character sequence." | MUST NOT | Not applicable | Binds the producer of a URI; the client forms none of its own. |
| "When a non-ASCII registered name represents an internationalized domain name intended for resolution via the DNS, the name must be transformed to the IDNA encoding [RFC3490] prior to name lookup." | MUST | Not applicable | Name lookup is the transport's own HTTP stack (N3). |
| "URI producers should provide these registered names in the IDNA encoding, rather than a percent-encoding, if they wish to maximize interoperability with legacy URI resolvers." | SHOULD | Not applicable | Binds the producer of a URI; the client forms none of its own. |

### §3.2.3 Port

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `port = *DIGIT` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it" |
| "A scheme may define a default port." | MAY | Not applicable | Binds the authors of URI scheme specifications. |
| "URI producers and normalizers should omit the port component and its ":" delimiter if port is empty or if its value would be the same as that of the scheme's default." | SHOULD | Implemented | The client produces no URI. As a normalizer, an origin takes the scheme's default port for a URL that writes it out and for one whose port is empty (`Origin.swift`). `RESTServiceRedirectTests.swift`: "A redirect that writes out the default port, or the host in capitals, stays within the origin"; `RESTServiceConfigurationTests.swift`: "A URL whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty has the base URL's origin and gets the configured header fields"; `RESTServiceRedirectTests.swift`: "A redirect whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty stays within the origin" |

### §3.3 Path

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `path = path-abempty / path-absolute / path-noscheme / path-rootless / path-empty` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them" |
| `path-abempty = *( "/" segment )` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them" |
| `path-absolute = "/" [ segment-nz *( "/" segment ) ]` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them" |
| `path-noscheme = segment-nz-nc *( "/" segment )` | ABNF | Implemented | `URL+URIReference.swift` refuses a colon in a relative reference's first segment, which Foundation reads as part of a path. `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation"; `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them" |
| `path-rootless = segment-nz *( "/" segment )` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "A relative reference against an http or https base, and a URI of another scheme without a host, still read" |
| `path-empty = 0<pchar>` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "An empty reference is the base URL without its fragment" |
| `segment = *pchar` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them" |
| `segment-nz = 1*pchar` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them" |
| `segment-nz-nc = 1*( unreserved / pct-encoded / sub-delims / "@" )` | ABNF | Implemented | `URL+URIReference.swift` refuses a colon in a relative reference's first segment. `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation" |
| `pchar = unreserved / pct-encoded / sub-delims / ":" / "@"` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written"; `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation" |
| "If a URI contains an authority component, then the path component must either be empty or begin with a slash ("/") character." | MUST | Implemented | Foundation's parser ends an authority at the first `/`, `?` or `#`, so the path after it is empty or begins with `/`. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them" |
| "In addition, a URI reference (Section 4.1) may be a relative-path reference, in which case the first path segment cannot contain a colon (":") character." | MAY | Implemented | `URL+URIReference.swift`. `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation"; `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them" |
| "A path is always defined for a URI, though the defined path may be empty (zero length)." | MAY | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`. `RESTServiceConfigurationTests.swift`: "A relative path resolves below a base URL with an empty path" |
| "Use of the slash character to indicate hierarchy is only required when a URI will be used as the context for relative references." | REQUIRED | Not applicable | Binds the producer of a URI; the client forms none of its own. |
| "Parameter types may be defined by scheme-specific semantics, but in most cases the syntax of a parameter is specific to the implementation of the URI's dereferencing algorithm." | MAY | Not applicable | Binds the authors of URI scheme specifications. |

### §3.4 Query

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `query = *( pchar / "/" / "?" )` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written"; `LocationTests.swift`: "RFC 3986 §5.4.2's abnormal examples resolve as it gives them" |
| "The characters slash ("/") and question mark ("?") may represent data within the query component." | MAY | Implemented | A query's `/` and `?` are kept as data, and dot segments in it are left alone. `LocationTests.swift`: "RFC 3986 §5.4.2's abnormal examples resolve as it gives them" |

### §3.5 Fragment

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `fragment = *( pchar / "/" / "?" )` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written"; `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation" |
| "Individual media types may define their own restrictions on or structures within the fragment identifier syntax for specifying different types of subsets, views, or external references that are identifiable as secondary resources by that media type." | MAY | Not applicable | Binds the authors of media type specifications. |
| "If the primary resource has multiple representations, as is often the case for resources whose representation is selected based on attributes of the retrieval request (a.k.a., content negotiation), then whatever is identified by the fragment should be consistent across all of those representations." | SHOULD | Not applicable | Binds the origin server's representations. |
| "Each representation should either define the fragment so that it corresponds to the same secondary resource, regardless of how it is represented, or should leave the fragment undefined (i.e., not found)." | SHOULD | Not applicable | Binds the origin server's representations. |

### §4.1 URI Reference

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `URI-reference = URI / relative-ref` | ABNF | Implemented | ``Location`` and ``WebLinks``, through `URL+URIReference.swift`. `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation"; `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them" |

### §4.2 Relative Reference

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `relative-ref = relative-part [ "?" query ] [ "#" fragment ]` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them"; `LocationTests.swift`: "A 3xx's Location resolves against the request's URL, each form of reference as RFC 3986 §5.2 says" |
| `relative-part = "//" authority path-abempty / path-absolute / path-noscheme / path-empty` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them"; `LocationTests.swift`: "A 3xx's Location resolves against the request's URL, each form of reference as RFC 3986 §5.2 says" |
| "Such a segment must be preceded by a dot-segment (e.g., "./this:that") to make a relative-path reference." | MUST | Implemented | `URL+URIReference.swift` looks for a scheme's colon only before the first `/`, so `./this:that` reads as a relative-path reference while `this:that` would be a scheme. `LocationTests.swift`: "./this:that is a relative-path reference, not a URI with the scheme this (RFC 3986 §4.2)" and "A value that is not one URI-reference throws MalformedLocation" |

### §4.3 Absolute URI

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `absolute-URI = scheme ":" hier-part [ "?" query ]` | ABNF | Implemented | Read through Foundation's RFC 3986 parser in `URL+URIReference.swift`, behind ``Location`` and ``WebLinks``. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them" |
| "URI scheme specifications must define their own syntax so that all strings matching their scheme-specific syntax will also match the <absolute-URI> grammar." | MUST | Not applicable | Binds the authors of URI scheme specifications. |

### §4.4 Same-Document Reference

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "When a same-document reference is dereferenced for a retrieval action, the target of that reference is defined to be within the same entity (representation, document, or message) as the reference; therefore, a dereference should not result in a new retrieval action." | SHOULD NOT | Implemented | ``Pages`` compares URLs without their fragments, so a next link to a fragment of the page it is on throws ``PageCycle`` and sends nothing. `PagesTests.swift`: "A next link to a fragment of the page it is on throws PageCycle after that page, sending one request (RFC 3986 §4.4)" |
| "As such, reference authors should not assume that a slightly different, though equivalent, reference URI will (or will not) be interpreted as a same-document reference by any given application." | SHOULD NOT | Not applicable | Binds the authors of references. |

### §4.5 Suffix Reference

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Although this practice of using suffix references is common, it should be avoided whenever possible and should never be used in situations where long-term references are expected." | SHOULD | Not applicable | Binds the authors of references. |

### §5.1 Establishing a Base URI

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A base URI must be established by the parser prior to parsing URI references that might be relative." | MUST | Implemented | ``Location`` and ``WebLinks`` take the base as their context, and a request's URL resolves against ``RESTServiceConfiguration/baseURL``; a relative URL with no base throws ``RESTServiceError/invalidRequest``. `LocationTests.swift`: "A 3xx's Location resolves against the request's URL, each form of reference as RFC 3986 §5.2 says"; `RESTServiceConfigurationTests.swift`: "A relative URL with no base URL configured throws invalidRequest and sends nothing" |
| "A base URI must conform to the <absolute-URI> syntax rule (Section 4.3)." | MUST | Implemented | A reference resolved against a base without a scheme throws. `LocationTests.swift`: "A relative reference against a base URL with no scheme throws MalformedLocation"; `RESTServiceConfigurationTests.swift`: "A relative URL resolved against a base URL without a scheme throws invalidRequest and sends nothing" |
| "If the base URI is obtained from a URI reference, then that reference must be converted to absolute form and stripped of any fragment component prior to its use as a base URI." | MUST | Implemented | A reference resolves against the base's absolute form, and never takes its fragment. `LocationTests.swift`: "A relative reference doesn't take the base URL's fragment"; `RESTServiceConfigurationTests.swift`: "A URL made relative to a relative URL of its own keeps that part when it resolves against the base URL" |

### §5.1.2 Base URI from the Encapsulating Entity

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Protocols that do not use the MIME message header syntax, but that do allow some form of tagged metadata to be included within messages, may define their own syntax for defining a base URI as part of a message." | MAY | Not applicable | Binds the authors of protocol specifications. |

### §5.1.3 Base URI from the Retrieval URI

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If no base URI is embedded and the representation is not encapsulated within some other entity, then, if a URI was used to retrieve the representation, that URI shall be considered the base URI." | SHALL | Implemented | A response's references resolve against ``RESTServiceResponse/url``, the URL the last redirect reached. `PagesTests.swift`: "A redirected page's relative next link resolves against the URL the page came from, not the one asked for"; `LocationTests.swift`: "A 3xx's Location resolves against the request's URL, each form of reference as RFC 3986 §5.2 says" |

### §5.2 Relative Resolution

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Applications may implement relative reference resolution by using some other algorithm, provided that the results match what would be given by this one." | MAY | Deviates | Foundation's `URL(string:relativeTo:)` resolves every relative-path and absolute-path reference as §5.2 does, but `URL+URIReference.swift` returns a reference with a scheme as it is, and Foundation keeps a network-path reference's path as written, so neither has its dot segments removed: `http://h/a/../b` stays as it is where §5.2.2 gives `http://h/b`. This holds for ``Location``, ``WebLinks`` and a request's URL. `LocationTests.swift`: "RFC 3986 §5.4.1's normal examples resolve as it gives them"; `LocationPropertyTests.swift`: "A relative reference without an authority resolves as RFC 3986 §5.2 says". REST-115 |

### §5.2.1 Pre-parse the Base URI

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Note that only the scheme component is required to be present in a base URI; the other components may be empty or undefined." | REQUIRED, MAY | Implemented | A base needs a scheme, and only an `http` or `https` result needs a host (RFC 9110 §4.2.1). `LocationTests.swift`: "A relative reference against a base URL with no scheme throws MalformedLocation"; `LocationTests.swift`: "A relative reference against an http or https base, and a URI of another scheme without a host, still read" |
| "Normalization of the base URI, as described in Sections 6.2.2 and 6.2.3, is optional." | OPTIONAL | Implemented | The base is used as it is, without normalization. `RESTServiceConfigurationTests.swift`: "A base URL without a trailing slash loses its last path segment, as RFC 3986 resolves it" |
| "A URI reference must be transformed to its target URI before it can be normalized." | MUST | Implemented | A request's URL is resolved against the base before its origin is compared with the base's (`_RESTService.swift`). `RESTServiceConfigurationTests.swift`: "A // reference to another host gets none of the configured header fields" |

### §5.2.2 Transform References

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A non-strict parser may ignore a scheme in the reference if it is identical to the base URI's scheme." | MAY | Implemented | The client is a strict parser: `http:g` against an `http` base keeps its scheme, and as an `http` URI without a host it throws (RFC 9110 §4.2.1). `LocationTests.swift`: "An http or https reference with an empty host throws MalformedLocation, as RFC 9110 §4.2.1 and §4.2.2 say a recipient must reject it" |

### §5.2.4 Remove Dot Segments

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Some applications may find it more efficient to implement the remove_dot_segments algorithm by using two segment stacks rather than strings." | MAY | Implemented | Foundation removes a relative reference's dot segments, with an algorithm of its own whose results match. `LocationTests.swift`: "RFC 3986 §5.4.2's abnormal examples resolve as it gives them" |

### §5.4.2 Abnormal Examples

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Although the following abnormal examples are unlikely to occur in normal practice, all URI parsers should be capable of resolving them consistently." | SHOULD | Implemented | Each of §5.4.2's examples resolves as it gives it; `http:g` is an `http` URI without a host, which RFC 9110 §4.2.1 has a recipient reject. `LocationTests.swift`: "RFC 3986 §5.4.2's abnormal examples resolve as it gives them"; `LocationTests.swift`: "An http or https reference with an empty host throws MalformedLocation, as RFC 9110 §4.2.1 and §4.2.2 say a recipient must reject it" |
| "Parsers must be careful in handling cases where there are more ".." segments in a relative-path reference than there are hierarchical levels in the base URI's path." | MUST | Implemented | `LocationTests.swift`: "RFC 3986 §5.4.2's abnormal examples resolve as it gives them"; `RESTServiceConfigurationTests.swift`: "A relative path starting with ../ climbs out of the base URL's directory" |
| "Similarly, parsers must remove the dot-segments "." and ".." when they are complete components of a path, but not when they are only part of a segment." | MUST | Deviates | A relative-path or absolute-path reference has them removed, as tests pin; a reference with a scheme or an authority keeps them (see §5.2). `LocationTests.swift`: "RFC 3986 §5.4.2's abnormal examples resolve as it gives them". REST-115 |
| "Its use should be avoided but is allowed for backward compatibility." | SHOULD | Not applicable | Binds the authors of references; the client reads such a reference strictly (see §5.2.2). |

### §6.1 Equivalence

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "In testing for equivalence, applications should not directly compare relative references; the references should be converted to their respective target URIs before comparison." | SHOULD NOT, SHOULD | Implemented | The client compares a request's origin after resolving its URL against the base, and ``Pages`` compares absolute URLs. `RESTServiceConfigurationTests.swift`: "A // reference to another host gets none of the configured header fields"; `PagesTests.swift`: "A page linking to itself throws PageCycle after it, sending one request" |
| "When URIs are compared to select (or avoid) a network action, such as retrieval of a representation, fragment components (if any) should be excluded from the comparison." | SHOULD | Implemented | ``Pages`` leaves out fragments when it compares a next URL with the pages it has read. `PagesTests.swift`: "A next link back to a page already read, with another fragment, throws PageCycle without reading it again (RFC 3986 §6.1)" and "A next link to a fragment of the page it is on throws PageCycle after that page, sending one request (RFC 3986 §4.4)" |

### §6.2.1 Simple String Comparison

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "In practical terms, character-by-character comparisons should be done codepoint-by-codepoint after conversion to a common character encoding." | SHOULD | Implemented | Origins compare as Swift strings and ``Pages`` compares Foundation `URL`s, each in one encoding. `RESTServiceRedirectPropertyTests.swift`: "A redirect keeps the fields the client sent exactly when its target has the origin of the URL redirected, whatever the two are" |

### §6.2.2 Syntax-Based Normalization

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Implementations may use logic based on the definitions provided by this specification to reduce the probability of false negatives." | MAY | Implemented | An origin lowercases its scheme and host and fills in the default port (`Origin.swift`). `RESTServiceRedirectTests.swift`: "A redirect that writes out the default port, or the host in capitals, stays within the origin" |

### §6.2.2.1 Case Normalization

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "For all URIs, the hexadecimal digits within a percent-encoding triplet (e.g., "%3a" versus "%3A") are case-insensitive and therefore should be normalized to use uppercase letters for the digits A-F." | SHOULD | Implemented | An origin's host is compared as Foundation decodes it (`url.host`), so the case of a triplet's digits makes no difference: `api.exa%6dple.com` and `api.exa%6Dple.com` both have the origin of `api.example.com`. `RESTServiceConfigurationTests.swift`: "A URL whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty has the base URL's origin and gets the configured header fields"; `RESTServiceRedirectTests.swift`: "A redirect whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty stays within the origin" |
| "When a URI uses components of the generic syntax, the component syntax equivalence rules always apply; namely, that the scheme and host are case-insensitive and therefore should be normalized to lowercase." | SHOULD | Implemented | `Origin.swift` lowercases both. `RESTServiceRedirectTests.swift`: "A redirect that writes out the default port, or the host in capitals, stays within the origin"; `RESTServiceConfigurationTests.swift`: "A URL whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty has the base URL's origin and gets the configured header fields"; `RESTServiceRedirectTests.swift`: "A redirect whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty stays within the origin" |

### §6.2.2.2 Percent-Encoding Normalization

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "These URIs should be normalized by decoding any percent-encoded octet that corresponds to an unreserved character, as described in Section 2.3." | SHOULD | Implemented | An origin's host is compared as Foundation decodes it (`url.host`). `RESTServiceConfigurationTests.swift`: "A URL whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty has the base URL's origin and gets the configured header fields"; `RESTServiceRedirectTests.swift`: "A redirect whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty stays within the origin" |

### §6.2.2.3 Path Segment Normalization

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "URI normalizers should remove dot-segments by applying the remove_dot_segments algorithm to the path, as described in Section 5.2.4." | SHOULD | Not applicable | Binds URI normalizers; the client normalizes only an origin, which has no path. Dot segments in resolving a reference are §5.2's row. |

### §6.2.3 Scheme-Based Normalization

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Implementations may use scheme-specific rules, at further processing cost, to reduce the probability of false negatives." | MAY | Implemented | An origin takes the `http` or `https` default port when none is written (`Origin.swift`). `RESTServiceConfigurationTests.swift`: "An absolute URL to the base URL's origin, its default port written out and its host in capitals, gets the configured header fields"; `RESTServiceConfigurationTests.swift`: "Another port is another origin, so it gets none of the configured header fields" |
| "In general, a URI that uses the generic syntax for authority with an empty path should be normalized to a path of "/"." | SHOULD | Not applicable | Binds URI normalizers; the client normalizes only an origin, which has no path. |
| "Likewise, an explicit ":port", for which the port is empty or the default for the scheme, is equivalent to one where the port and its ":" delimiter are elided and thus should be removed by scheme-based normalization." | SHOULD | Implemented | An origin takes the default port for a URL that writes it out and for one whose port is empty (`Origin.swift`). `RESTServiceRedirectTests.swift`: "A redirect that writes out the default port, or the host in capitals, stays within the origin"; `RESTServiceConfigurationTests.swift`: "A URL whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty has the base URL's origin and gets the configured header fields"; `RESTServiceRedirectTests.swift`: "A redirect whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty stays within the origin" |
| "When a scheme defines a default for authority and a URI reference to that default is desired, the reference should be normalized to an empty authority for the sake of uniformity, brevity, and internationalization." | SHOULD | Not applicable | Neither `http` nor `https` defines a default authority, and the client produces no reference. |
| "If, however, either the userinfo or port subcomponents are non-empty, then the host should be given explicitly even if it matches the default." | SHOULD | Not applicable | Binds the producer of a URI; the client forms none of its own. |
| "Normalization should not remove delimiters when their associated component is empty unless licensed to do so by the scheme specification." | SHOULD NOT | Implemented | An origin drops an empty port's `:`, which RFC 9110 §4.2.3 licenses for `http` and `https`. `RESTServiceConfigurationTests.swift`: "A URL whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty has the base URL's origin and gets the configured header fields"; `RESTServiceRedirectTests.swift`: "A redirect whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty stays within the origin" |

### §7 Security Considerations

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "However, as URIs are often used to provide a compact set of instructions for access to network resources, care must be taken to properly interpret the data within a URI, to prevent that data from causing unintended access, and to avoid including data that should not be revealed in plain text." | MUST, SHOULD NOT | Implemented | References are read strictly (see §§3 to 5), and the client logs only a URL's host. `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation"; `RESTServiceLoggingTests.swift`: "A request answered with a success logs one debug record, with its method and host alone" |

### §7.1 Reliability and Consistency

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A specific URI scheme may define additional semantics, such as name persistence, if those semantics are required of all naming authorities for that scheme." | MAY, REQUIRED | Not applicable | Binds the authors of URI scheme specifications. |

### §7.2 Malicious Construction

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Applications should prevent dereference of a URI that specifies a TCP port number within the "well-known port" range (0 - 1023) unless the protocol being used to dereference that URI is compatible with the protocol expected on that well-known port." | SHOULD | Not applicable | Dereferencing a URI is the transport's own HTTP stack (N3). |
| "Although IANA maintains a registry of well-known ports, applications should make such restrictions user-configurable to avoid preventing the deployment of new services." | SHOULD | Not applicable | Dereferencing a URI is the transport's own HTTP stack (N3). |
| "When a URI contains percent-encoded octets that match the delimiters for a given resolution or dereference protocol (for example, CR and LF characters for the TELNET protocol), these percent-encodings must not be decoded before transmission across that protocol." | MUST NOT | Implemented | The client decodes no part of a request's URL: `%0D%0A` in the path or query reaches the server over AsyncHTTPClient, and URLSession, as written, so no CR or LF ends the request line. `URLSessionTransportSpecConformanceTests.swift`: "A request URL's percent-encoded octets (%2F, %25, %20, %0D%0A) reach URLSession as written, in the path and the query, whether the URL is absolute or relative to the base (RFC 3986 §2.4, §7.2)"; `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A request URL's percent-encoded octets (%2F, %25, %20, %0D%0A) reach the server as written, in the path and the query, whether the URL is absolute or relative to the base (RFC 3986 §2.4, §7.2)" |

### §7.3 Back-End Transcoding

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Percent-encoded octets must be decoded at some point during the dereference process." | MUST | Not applicable | Dereferencing a URI is the transport's own HTTP stack and the server (N3). |
| "Applications must split the URI into its components and subcomponents prior to decoding the octets, as otherwise the decoded octets might be mistaken for delimiters." | MUST | Not applicable | The client decodes no component but an origin's host, which Foundation decodes after parsing; dereferencing is the transport's (N3). |
| "Security checks of the data within a URI should be applied after decoding the octets." | SHOULD | Implemented | The client's one security check on a URI, whether a request or redirect stays within an origin, compares the host Foundation decodes (`url.host`). `RESTServiceConfigurationTests.swift`: "A URL whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty has the base URL's origin and gets the configured header fields"; `RESTServiceRedirectTests.swift`: "A redirect whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty stays within the origin" |
| "Note, however, that the "%00" percent-encoding (NUL) may require special handling and should be rejected if the application is not expecting to receive raw data within a component." | MAY, SHOULD | Not applicable | The client decodes no component's octets, so none reaches it as a raw NUL; dereferencing is the transport's (N3). |
| "Special care should be taken when the URI path interpretation process involves the use of a back-end file system or related system functions." | SHOULD | Not applicable | Server-only: the client interprets no path. |
| "Implementers should research the reserved names and characters for the types of storage device that may be attached to their applications and restrict the use of data obtained from URI components accordingly." | SHOULD, MAY | Not applicable | Server-only: the client names no file from a URI's components. |

### §7.4 Rare IP Address Formats

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If this filtering is performed, literals should be converted to numeric form and filtered based on the numeric value, and not on a prefix or suffix of the string form." | SHOULD | Not applicable | The client filters no address. |

### §7.5 Sensitive Information

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "URI producers should not provide a URI that contains a username or password that is intended to be secret." | SHOULD NOT | Not applicable | Binds the producer of a URI; the client forms none of its own. |
| "A password appearing within the userinfo component is deprecated and should be considered an error (or simply ignored) except in those rare cases where the 'password' parameter is intended to be public." | SHOULD | Implemented | An `http` or `https` reference with a userinfo throws, and a request URL's userinfo is never sent. `LocationTests.swift`: "A reference giving an http or https URL a userinfo throws MalformedLocation, as RFC 9110 §4.2.4 makes it an error"; `AsyncHTTPClientTransportSpecConformanceTests.swift`: "A request URL's userinfo is sent in neither the request target nor any field, and the request is answered (RFC 9110 §4.2.4)" |

### §7.6 Semantic Attacks

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "User agents may be able to reduce the impact of such attacks by distinguishing the various components of the URI when they are rendered, such as by using a different color or tone to render userinfo if any is present, though there is no panacea." | MAY | Not applicable | The client renders nothing for a user (N4). |

## RFC 6454

RFC 6454, The Web Origin Concept, as the client compares origins: the configured header fields
go only to requests for the base URL's origin, and a redirect to another origin loses the fields
the request was sent with (`Sources/RESTService/Client/Origin.swift`, used by `_RESTService.swift`
and by the URLSession transport's `Sources/RESTServiceURLSession/Transport/RedirectDelegate.swift`).
AsyncHTTPClient compares origins itself when it follows a redirect (N3); its redirects are
REST-109. The client neither sends nor reads the Origin header field, which a user agent sends on
behalf of the scripts it runs.

RFC 6454 states its origin algorithm (§4) and comparison (§5) without key words. Rows of kind Rule
quote those steps, as the client follows them. Serializing an origin (§6) only feeds the Origin
field, which the client doesn't generate.

### §2.2 Syntax Notation

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "OWS SHOULD either not be produced or be produced as a single SP." | SHOULD | Implemented | The client adds no Origin field, the only field this grammar defines; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "Multiple OWS octets that occur within field-content SHOULD either be replaced with a single SP or transformed to all SP octets (each octet other than SP replaced with SP) before interpreting the field value or forwarding the message downstream." | SHOULD | Not applicable | Binds the recipient of an Origin field, a server. |
| `OWS = *( SP / HTAB / obs-fold )` | ABNF | Not applicable | Used only by the Origin field, which the client neither generates nor reads. |
| `obs-fold = CRLF ( SP / HTAB )` | ABNF | Not applicable | Used only by the Origin field, which the client neither generates nor reads. |

### §4 Origin of a URI

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If the URI does not use a hierarchical element as a naming authority (see [RFC3986], Section 3.2) or if the URI is not an absolute URI, then generate a fresh globally unique identifier and return that value." | Rule | Implemented | No URL without a host is compared as an origin: a request needs a host to be sent, and the redirect delegate treats a redirect from or to a URL without a host as leaving the origin. `RESTServiceGetTests.swift`: "A URL without a scheme or host throws invalidRequest, and nothing is sent"; `RESTServiceConfigurationTests.swift`: "A relative URL resolved against a base URL with a scheme but no host throws invalidRequest and sends nothing" |
| "Let uri-scheme be the scheme component of the URI, converted to lowercase." | Rule | Implemented | `Origin.swift` lowercases the scheme. `RESTServiceConfigurationTests.swift`: "A URL whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty has the base URL's origin and gets the configured header fields"; `RESTServiceRedirectTests.swift`: "A redirect whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty stays within the origin" |
| "If the implementation doesn't support the protocol given by uri-scheme, then generate a fresh globally unique identifier and return that value." | Rule | Implemented | A request for a scheme the transport doesn't support throws ``RESTServiceError/invalidRequest`` and is never sent, so its origin is never compared with a sent one. `AsyncHTTPClientTransportContractTests.swift`: "A request the transport can't send throws invalidRequest, and the server's first request is the next one sent" |
| "If uri-scheme is "file", the implementation MAY return an implementation-defined value." | MAY | Implemented | The option isn't taken: a `file` URL has no host, so it is never sent. `RESTServiceGetTests.swift`: "A URL without a scheme or host throws invalidRequest, and nothing is sent" |
| "Let uri-host be the host component of the URI, converted to lower case (using the i;ascii-casemap collation defined in [RFC4790])." | Rule | Implemented | `Origin.swift`. `RESTServiceRedirectTests.swift`: "A redirect that writes out the default port, or the host in capitals, stays within the origin"; `RESTServiceConfigurationTests.swift`: "An absolute URL to the base URL's origin, its default port written out and its host in capitals, gets the configured header fields" |
| "Let uri-port be the default port for the protocol given by uri-scheme." | Rule | Implemented | `Origin.swift`: 80 for `http`, 443 for `https`. `RESTServiceRedirectTests.swift`: "A redirect that writes out the default port, or the host in capitals, stays within the origin" |
| "Let uri-port be the port component of the URI." | Rule | Implemented | `Origin.swift`. `RESTServiceConfigurationTests.swift`: "Another port is another origin, so it gets none of the configured header fields"; `RESTServiceRedirectTests.swift`: "A redirect to another port, scheme or host is to another origin" |
| "Return the triple (uri-scheme, uri-host, uri-port)." | Rule | Implemented | `Origin.swift`. `RESTServiceRedirectPropertyTests.swift`: "A redirect keeps the fields the client sent exactly when its target has the origin of the URL redirected, whatever the two are" |

### §5 Comparing Origins

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If the two origins are scheme/host/port triples, the two origins are the same if, and only if, they have identical schemes, hosts, and ports." | Rule | Implemented | `Origin.swift` compares the three. `RESTServiceRedirectPropertyTests.swift`: "A redirect keeps the fields the client sent exactly when its target has the origin of the URL redirected, whatever the two are"; `RESTServiceRedirectTests.swift`: "A redirect to another port, scheme or host is to another origin" |
| "An origin that is a globally unique identifier cannot be the same as an origin that is a scheme/host/port triple." | Rule | Implemented | A URL without a host is never compared as the same origin as another (see §4). `RESTServiceConfigurationTests.swift`: "A relative URL resolved against a base URL with a scheme but no host throws invalidRequest and sends nothing" |
| "Two URIs are same-origin if their origins are the same." | Rule | Implemented | `RESTServiceRedirectPropertyTests.swift`: "A redirect keeps the fields the client sent exactly when its target has the origin of the URL redirected, whatever the two are"; `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |

### §7.1 Syntax

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `origin = "Origin:" OWS origin-list-or-null OWS` | ABNF | Not applicable | The client neither generates nor reads the Origin field. |
| `origin-list-or-null = %x6E %x75 %x6C %x6C / origin-list` | ABNF | Not applicable | The client neither generates nor reads the Origin field. |
| `origin-list = serialized-origin *( SP serialized-origin )` | ABNF | Not applicable | The client neither generates nor reads the Origin field. |
| `serialized-origin = scheme "://" host [ ":" port ]` | ABNF | Not applicable | The client neither generates nor reads the Origin field. |

### §7.2 Semantics

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If one of those scripts causes the user agent to issue an HTTP request, the user agent MAY use the Origin header field to inform the server of the security context in which the script was executing when it caused the user agent to issue the request." | MAY | Not applicable | Binds a user agent that runs scripts on behalf of origins, such as a browser; the client runs none. |
| "In those cases, the user agent MAY list all the origins in the Origin header field." | MAY | Not applicable | Binds a user agent that runs scripts on behalf of origins, such as a browser; the client runs none. |
| "For example, if the HTTP request was initially issued by one origin but then later redirected by another origin, the user agent MAY inform the server that two origins were involved in causing the user agent to issue the request." | MAY | Not applicable | Binds a user agent that runs scripts on behalf of origins, such as a browser; the client runs none. |

### §7.3 User Agent Requirements

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The user agent MAY include an Origin header field in any HTTP request." | MAY | Implemented | The option isn't taken: the client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "The user agent MUST NOT include more than one Origin header field in any HTTP request." | MUST NOT | Implemented | The client adds no such field of its own; a request carries only the configured fields and what the request modifier sets. ``RESTServiceConfiguration/headerFields``. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "Whenever a user agent issues an HTTP request from a "privacy-sensitive" context, the user agent MUST send the value "null" in the Origin header field." | MUST | Not applicable | RFC 6454 leaves privacy-sensitive contexts for applications to designate; a service built on RESTService that designates one sets the field through its request modifier (N1). |
| "When generating an Origin header field, the user agent MUST meet the following requirements:" | MUST | Implemented | The client generates no Origin field. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "Each of the serialized-origin productions in the grammar MUST be the ascii-serialization of an origin." | MUST | Implemented | The client generates no Origin field. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |
| "In particular, if the user agent would generate two consecutive serialized-origins, the user agent MUST NOT generate the second one." | MUST NOT | Implemented | The client generates no Origin field. `RESTServicePropertyTests.swift`: "The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are" |

### §8.2 Divergent Units of Isolation

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "This practice is problematic for a number of reasons and is NOT RECOMMENDED:" | NOT RECOMMENDED | Implemented | An origin holds the whole host, so a subdomain is another origin. `RESTServiceRedirectTests.swift`: "A redirect to another port, scheme or host is to another origin" |

## RFC 4291

RFC 4291, IP Version 6 Addressing Architecture, only for the text forms of an IPv6 address that a
URI's IP-literal holds (§2.2), which RFC 3986's `IPv6address` rule spells out and
`URL+URIReference.swift` checks with the platform's `inet_pton`. The rest of RFC 4291 (address
types, scopes, prefixes and what a node must recognize) binds IPv6 nodes, so it doesn't apply.
RFC 4291 holds no key words; its rows, of kind Rule, quote §2.2's rules.

### §2.2 Text Representation of Addresses

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The preferred form is x:x:x:x:x:x:x:x, where the 'x's are one to four hexadecimal digits of the eight 16-bit pieces of the address." | Rule | Implemented | `URL+URIReference.swift`. `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it"; `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation" |
| "Note that it is not necessary to write the leading zeros in an individual field, but there must be at least one numeral in every field (except for the case described in 2.)." | Rule | Implemented | `URL+URIReference.swift`. `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it" |
| "The use of "::" indicates one or more groups of 16 bits of zeros." | Rule | Implemented | `URL+URIReference.swift`. `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it" |
| "The "::" can only appear once in an address." | Rule | Implemented | `URL+URIReference.swift`. `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation" |
| "The "::" can also be used to compress leading or trailing zeros in an address." | Rule | Implemented | `inet_pton` reads both a leading and a trailing `::`. `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it" (`[::1]`) and "An IPv6 literal whose trailing zeros are compressed to :: is the reference's host (RFC 4291 §2.2)" (`[2001:db8::]`) |
| "An alternative form that is sometimes more convenient when dealing with a mixed environment of IPv4 and IPv6 nodes is x:x:x:x:x:x:d.d.d.d, where the 'x's are the hexadecimal values of the six high-order 16-bit pieces of the address, and the 'd's are the decimal values of the four low-order 8-bit pieces of the address (standard IPv4 representation)." | Rule | Implemented | `URL+URIReference.swift`. `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it"; `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation" |

## RFC 5234

RFC 5234, Augmented BNF for Syntax Specifications, as the header parsers read the grammars written
in it: their core rules (Appendix B.1), the case-insensitivity of quoted strings (§2.3), and the
rule that whitespace is never implicit (§3.1). The parsers are written with swift-parsing, one
per grammar, in `Sources/RESTService/HeaderFields/` and its shared `Parsing/` folder. The rest of
RFC 5234, its operators (§3) and the ABNF definition of ABNF (§4), defines how a grammar is
written; the client reads no grammar, so §4's rules don't apply. RFC 5234 holds no key words; its
rows of kind Rule quote the sentences a parser follows.

### §2.3 Terminal Values

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Literal text strings are interpreted as a concatenated set of printable characters." | Rule | Implemented | A literal is matched as its characters in order, such as RFC 8187's `UTF-8` before a `title*` value. `WebLinksTests.swift`: "title* wins over title, in either order" |
| "ABNF strings are case insensitive and the character set for these strings is US-ASCII." | Rule | Implemented | A literal without `%s` matches in any case: `utf-8` is RFC 8187's `"UTF-8"`, and `bearer` is RFC 6750's `"Bearer"`. `WebLinksTests.swift`: "title* wins over title, in either order"; `AuthorizationTests.swift`: "A scheme compares case-insensitively, a token68 exactly" |
| "To specify a rule that is case sensitive, specify the characters individually." | Rule | Not applicable | Says how a grammar is written; the parsers read RFC 7405's `%s` strings case-sensitively (see RFC 7405 §2.1). |

### §3.1 Concatenation: Rule1 Rule2

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "This specification for ABNF does not provide for implicit specification of linear white space." | Rule | Implemented | A parser takes whitespace only where its grammar writes OWS, BWS or RWS (`HeaderFields/Parsing/OptionalWhitespace.swift`). `MediaTypeTests.swift`: "Whitespace around a parameter's = throws MalformedMediaType, as RFC 9110 §5.6.6 allows none"; `MediaTypeTests.swift`: "Spaces and tabs around each ; are optional whitespace" |
| "Any grammar that wishes to permit linear white space around delimiters or string segments must specify it explicitly." | MUST | Not applicable | Binds the authors of grammars. |

### §4 ABNF Definition of ABNF

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `rulelist = 1*( rule / (*c-wsp c-nl) )` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `rule = rulename defined-as elements c-nl` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `rulename = ALPHA *(ALPHA / DIGIT / "-")` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `defined-as = *c-wsp ("=" / "=/") *c-wsp` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `elements = alternation *c-wsp` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `c-wsp = WSP / (c-nl WSP)` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `c-nl = comment / CRLF` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `comment = ";" *(WSP / VCHAR) CRLF` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `alternation = concatenation *(*c-wsp "/" *c-wsp concatenation)` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `concatenation = repetition *(1*c-wsp repetition)` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `repetition = [repeat] element` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `repeat = 1*DIGIT / (*DIGIT "*" *DIGIT)` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `element = rulename / group / option / char-val / num-val / prose-val` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `group = "(" *c-wsp alternation *c-wsp ")"` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `option = "[" *c-wsp alternation *c-wsp "]"` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `char-val = DQUOTE *(%x20-21 / %x23-7E) DQUOTE` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. RFC 7405 §2.2 replaces it. |
| `num-val = "%" (bin-val / dec-val / hex-val)` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `bin-val = "b" 1*BIT [ 1*("." 1*BIT) / ("-" 1*BIT) ]` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `dec-val = "d" 1*DIGIT [ 1*("." 1*DIGIT) / ("-" 1*DIGIT) ]` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `hex-val = "x" 1*HEXDIG [ 1*("." 1*HEXDIG) / ("-" 1*HEXDIG) ]` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `prose-val = "<" *(%x20-3D / %x3F-7E) ">"` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |

### Appendix B.1 Core Rules

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `ALPHA = %x41-5A / %x61-7A` | ABNF | Implemented | In a token's tchar (`HeaderFields/Parsing/Token.swift`) and a URI's scheme. `AllowTests.swift`: "Every tchar a token allows reads as part of a method"; `MediaTypeTests.swift`: "Every tchar may appear in a token" |
| `BIT = "0" / "1"` | ABNF | Not applicable | Used only by ABNF's own `bin-val`; no grammar the client parses uses it. |
| `CHAR = %x01-7F` | ABNF | Not applicable | No grammar the client parses uses it. |
| `CR = %x0D` | ABNF | Not applicable | Used only in line endings, which frame messages and fields on the wire, the transport's own HTTP stack (N3). A CR inside a field value is RFC 9110 §5.5's row. |
| `CRLF = CR LF` | ABNF | Not applicable | Used only in line endings, which frame messages and fields on the wire, the transport's own HTTP stack (N3). A CR inside a field value is RFC 9110 §5.5's row. |
| `CTL = %x00-1F / %x7F` | ABNF | Not applicable | No grammar the client parses uses it; each names the characters it allows instead, so a control character is refused, as in RFC 9110 §5.6.4's rows. |
| `DIGIT = %x30-39` | ABNF | Implemented | In delta-seconds (`HeaderFields/Parsing/DeltaSeconds.swift`), dates and Content-Length; any other digit, such as `١` or `１`, is refused. `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter"; `HTTPResponse+BodyLengthTests.swift`: "A Content-Length that isn't only ASCII digits announces no length" |
| `DQUOTE = %x22` | ABNF | Implemented | Around a quoted-string (`HeaderFields/Parsing/QuotedString.swift`) and an entity tag. `MediaTypeTests.swift`: "A quoted-string is read without its quotes, each quoted-pair as the character after the backslash"; `MediaTypeTests.swift`: "An unterminated quoted-string throws MalformedMediaType" |
| `HEXDIG = DIGIT / "A" / "B" / "C" / "D" / "E" / "F"` | ABNF | Implemented | In a URI's pct-encoded triplets, an IPv6 address and RFC 8187's encoded values, in either case as §2.3 makes `"A"` to `"F"`. `LocationTests.swift`: "A value that is not one URI-reference throws MalformedLocation"; `LocationTests.swift`: "An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it" |
| `HTAB = %x09` | ABNF | Implemented | In OWS (`HeaderFields/Parsing/OptionalWhitespace.swift`) and a quoted-string. `MediaTypeTests.swift`: "Spaces and tabs around each ; are optional whitespace" |
| `LF = %x0A` | ABNF | Not applicable | Used only in line endings, which frame messages and fields on the wire, the transport's own HTTP stack (N3). An LF inside a field value is RFC 9110 §5.5's row. |
| `LWSP = *(WSP / CRLF WSP)` | ABNF | Not applicable | No grammar the client parses uses it. |
| `OCTET = %x00-FF` | ABNF | Not applicable | Used only by RFC 9112's message-body, the transport's own HTTP stack (N3); a body reaches the caller as bytes. |
| `SP = %x20` | ABNF | Implemented | In OWS (`HeaderFields/Parsing/OptionalWhitespace.swift`) and a quoted-string. `MediaTypeTests.swift`: "Spaces and tabs around each ; are optional whitespace" |
| `VCHAR = %x21-7E` | ABNF | Implemented | In a quoted-pair (`HeaderFields/Parsing/QuotedString.swift`). `MediaTypeTests.swift`: "A quoted-pair may escape any visible character, a space or a tab, which then reads as itself" |
| `WSP = SP / HTAB` | ABNF | Not applicable | No grammar the client parses uses it; RFC 9110 writes OWS as `SP / HTAB` itself. |

## RFC 7405

RFC 7405, Case-Sensitive String Support in ABNF, which adds `%s` and `%i` to RFC 5234's quoted
strings. RFC 9110 writes its case-sensitive literals with `%s`: the day and month names and `GMT`
of an HTTP-date, and an entity tag's `W/`. Its rule changes to RFC 5234 §4 define how a grammar is
written, so they don't apply. RFC 7405 holds no key words; its rows of kind Rule quote what a
parser follows.

### §1 Introduction

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Literals for case-sensitive matching must be specified using the numeric representation of those characters, which is inconvenient and error prone both to write and read." | MUST | Not applicable | Describes how RFC 5234 grammars are written, which RFC 7405 changes. |

### §2.1 Terminal Values - Literal Text Strings

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Literal text strings in ABNF may be either case sensitive or case insensitive." | MAY | Implemented | Each parser matches a literal as its grammar's prefix says. `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter"; `WebLinksTests.swift`: "title* wins over title, in either order" |
| `%s = case-sensitive` | ABNF | Implemented | An HTTP-date's `%s` day name, month and `GMT` (`HeaderFields/Dates/HTTPDate.swift`) and an entity tag's `%s"W/"` (``EntityTag/isWeak``) match only as written: `wed`, `oct`, `gmt` and `w/` are refused. `RetryAfterTests.swift`: "A malformed value throws MalformedRetryAfter"; `EntityTagTests.swift`: "A value that isn't one entity tag throws MalformedEntityTag" |
| `%i = case-insensitive` | ABNF | Implemented | A literal without `%s` matches in any case. `WebLinksTests.swift`: "title* wins over title, in either order"; `AuthorizationTests.swift`: "A scheme compares case-insensitively, a token68 exactly" |
| "To be consistent with prior implementations of ABNF, having no prefix means that the string is case insensitive and is equivalent to having the "%i" prefix." | Rule | Implemented | A literal without a prefix matches in any case: `utf-8` is RFC 8187's `"UTF-8"`, and `bearer` is RFC 6750's `"Bearer"`. `WebLinksTests.swift`: "title* wins over title, in either order"; `AuthorizationTests.swift`: "A scheme compares case-insensitively, a token68 exactly" |

### §2.2 ABNF Definition of ABNF - char-val

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `char-val = case-insensitive-string / case-sensitive-string` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `case-insensitive-string = [ "%i" ] quoted-string` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `case-sensitive-string = "%s" quoted-string` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. |
| `quoted-string = DQUOTE *(%x20-21 / %x23-7E) DQUOTE` | ABNF | Not applicable | Defines how a grammar is written; the client reads no grammar. This is ABNF's own quoted string, not RFC 9110's. |

## RFC 7617

RFC 7617, The 'Basic' HTTP Authentication Scheme, as ``Credentials/basic(userID:password:)``
encodes credentials, ``Credentials/userPass`` decodes them and ``Challenge`` reads a Basic
challenge. Asking the user for a password, answering a challenge and deciding which requests carry
credentials again are auth flows, outside the charter (N8). Besides its key-word sentences, its
rows of kind Rule quote the steps a client takes to build credentials (§2).

### §2 The 'Basic' Authentication Scheme

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The authentication parameter 'realm' is REQUIRED ([RFC7235], Section 2.2)." | REQUIRED | Not applicable | Server-only, in the challenges it sends; ``Challenge/realm`` reads it. |
| "The authentication parameter 'charset' is OPTIONAL (see Section 2.1)." | OPTIONAL | Not applicable | Server-only, in the challenges it sends; ``Challenge/subscript(parameter:)`` reads it. |
| "No other authentication parameters are defined -- unknown parameters MUST be ignored by recipients, and new parameters can only be defined by revising this specification." | MUST | Implemented | A Basic challenge's other parameters are read and kept, and nothing acts on them. ``Challenge``. `WWWAuthenticateTests.swift`: "A quoted-pair reads as the character after the backslash" (`Basic realm="…", r="…"`) |
| "Note that both scheme and parameter names are matched case-insensitively." | Rule | Implemented | ``Challenge`` and ``Credentials`` compare schemes and parameter names in any case, and ``Credentials/userPass`` reads a `BASIC` scheme. `AuthorizationTests.swift`: "A Basic scheme reads in any case"; `WWWAuthenticateTests.swift`: "Schemes and parameter names read in any case, and compare case-insensitively" |
| "For credentials, the "token68" syntax defined in Section 2.1 of [RFC7235] is used." | Rule | Implemented | ``Credentials/basic(userID:password:)`` sends the encoded user-pass as a token68. `AuthorizationTests.swift`: "Basic credentials encode RFC 7617's examples, ASCII and UTF-8"; `AuthorizationTests.swift`: "A token68 parses whole, = padding included" |
| "To receive authorization, the client" (1) "obtains the user-id and password from the user," | Rule | Not applicable | Asking the user is an auth flow, outside the charter (N8); the caller passes the user-id and password. |
| "To receive authorization, the client" (2) "constructs the user-pass by concatenating the user-id, a single colon (":") character, and the password," | Rule | Implemented | ``Credentials/basic(userID:password:)``. `AuthorizationTests.swift`: "Basic credentials encode RFC 7617's examples, ASCII and UTF-8" |
| "To receive authorization, the client" (3) "encodes the user-pass into an octet sequence (see below for a discussion of character encoding schemes)," | Rule | Implemented | The user-pass is encoded in UTF-8, after Normalization Form C. `AuthorizationTests.swift`: "Basic credentials encode RFC 7617's examples, ASCII and UTF-8"; `AuthorizationTests.swift`: "A user-id and password are encoded in Normalization Form C, as charset=UTF-8 asks" |
| "To receive authorization, the client" (4) "and obtains the basic-credentials by encoding this octet sequence using Base64 ([RFC4648], Section 4) into a sequence of US-ASCII characters ([RFC0020])." | Rule | Implemented | Encoded with Foundation's base64, as the RFC 4648 rows say. `AuthorizationTests.swift`: "Basic credentials encode RFC 7617's examples, ASCII and UTF-8"; `AuthenticationPropertyTests.swift`: "Any user-id without a colon and any password encode as Basic credentials and decode back" |
| "For backwards compatibility reasons, this specification continues to leave the default encoding undefined, as long as it is compatible with US-ASCII (mapping any US-ASCII character to a single octet matching the US-ASCII character code)." | Rule | Implemented | UTF-8 is used for every server, and it maps each US-ASCII character to its own octet. `AuthorizationTests.swift`: "Basic credentials encode RFC 7617's examples, ASCII and UTF-8" |
| "The user-id and password MUST NOT contain any control characters (see "CTL" in Appendix B.1 of [RFC5234])." | MUST NOT | Implemented | Building credentials from a user-id or password holding one throws ``MalformedAuthentication``, and so does reading one from ``Credentials/userPass``. `AuthorizationTests.swift`: "A user-id or password holding a control character throws MalformedAuthentication"; `AuthorizationTests.swift`: "Basic credentials that don't decode to a user-pass throw MalformedAuthentication when read" |
| "Furthermore, a user-id containing a colon character is invalid, as the first colon in a user-pass string separates user-id and password from one another; text after the first colon is part of the password." | Rule | Implemented | Building credentials from a user-id holding a colon throws ``MalformedAuthentication``; decoding ends the user-id at the first colon. `AuthorizationTests.swift`: "A user-id holding a colon throws MalformedAuthentication"; `AuthorizationTests.swift`: "Basic credentials decode back to their user-id and password, non-ASCII ones included" |

### §2.1 The 'charset' auth-param

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "It indicates that the server expects character data to be converted to Unicode Normalization Form C ("NFC"; see Section 3 of [RFC5198]) and to be encoded into octets using the UTF-8 character encoding scheme ([RFC3629])." | Rule | Implemented | The client always converts to NFC and encodes in UTF-8, so it meets a `charset="UTF-8"` challenge without reading it, as Appendix B.1 says of a user agent that defaults to UTF-8. `AuthorizationTests.swift`: "A user-id and password are encoded in Normalization Form C, as charset=UTF-8 asks" |
| "For the user-id, recipients MUST support all characters defined in the "UsernameCasePreserved" profile defined in Section 3.3 of [RFC7613], with the exception of the colon (":") character." | MUST | Not applicable | Binds the server that receives the credentials. The client encodes and decodes any user-id without a colon or a control character. |
| "For the password, recipients MUST support all characters defined in the "OpaqueString" profile defined in Section 4.2 of [RFC7613]." | MUST | Not applicable | Binds the server that receives the credentials. The client encodes and decodes any password without a control character. |

### §2.2 Reusing Credentials

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A client SHOULD assume that resources identified by URIs with a prefix-match of the authentication scope are also within the protection space specified by the realm value of that authenticated request." | SHOULD | Not applicable | Deciding which requests carry credentials after a challenge is an auth flow, outside the charter (N8); the caller attaches them. |
| "A client MAY preemptively send the corresponding Authorization header field with requests for resources in that space without receipt of another challenge from the server." | MAY | Implemented | Configured header fields, an `Authorization` among them, go to every request for the base URL's origin without a challenge. ``RESTServiceConfiguration/headerFields``. `RESTServiceConfigurationTests.swift`: "An absolute URL to the base URL's origin, its default port written out and its host in capitals, gets the configured header fields" |
| "Similarly, when a client sends a request to a proxy, it MAY reuse a user-id and password in the Proxy-Authorization header field without receiving another challenge from the proxy server." | MAY | Implemented | A request modifier or the configured header fields send a ``ProxyAuthorization`` on any request without a challenge. `AuthorizationTests.swift`: "Proxy-Authorization is sent under its own name, in the same form" |

### §4 Security Considerations

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Because Basic authentication involves the cleartext transmission of passwords, it SHOULD NOT be used (without enhancements such as HTTPS [RFC2818]) to protect sensitive or valuable information." | SHOULD NOT | Not applicable | Binds the service that chooses Basic for information it judges sensitive; the caller picks the scheme of the URLs it sends credentials to. |

## RFC 6750

RFC 6750, The OAuth 2.0 Authorization Framework: Bearer Token Usage, as ``Credentials/bearer(_:)``
sends a token in an `Authorization` field and ``Challenge`` reads a Bearer challenge's attributes.
Obtaining, refreshing and storing tokens is OAuth's flow, outside the charter (N8). Its rules for
resource servers, authorization servers and token issuers don't bind the client; their rows say
where the client reads what those send.

### §2 Authenticated Requests

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Clients MUST NOT use more than one method to transmit the token in each request." | MUST NOT | Implemented | The client sends a token only in the `Authorization` field the caller sets with ``Credentials/bearer(_:)``, and adds no `access_token` to a body or a query. `AuthorizationTests.swift`: "A request modifier setting Bearer credentials sends exactly Authorization: Bearer <token>" |

### §2.1 Authorization Request Header Field

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `b64token = 1*( ALPHA / DIGIT / "-" / "." / "_" / "~" / "+" / "/" ) *"="` | ABNF | Implemented | `HeaderFields/Parsing/Token68.swift`, the same rule as RFC 9110's token68. `AuthorizationTests.swift`: "Bearer credentials hold the token as their token68, padding included"; `AuthorizationTests.swift`: "A token that is not a b64token throws MalformedAuthentication" |
| `credentials = "Bearer" 1*SP b64token` | ABNF | Implemented | ``Credentials/bearer(_:)``; a parsed `Bearer` matches in any case, as RFC 5234 §2.3 reads a literal. `AuthorizationTests.swift`: "Bearer credentials hold the token as their token68, padding included"; `AuthorizationTests.swift`: "A scheme compares case-insensitively, a token68 exactly" |
| "Clients SHOULD make authenticated requests with a bearer token using the "Authorization" request header field with the "Bearer" HTTP authorization scheme." | SHOULD | Implemented | ``Credentials/bearer(_:)`` in an ``Authorization`` is the one way the client sends a token. `AuthorizationTests.swift`: "A request modifier setting Bearer credentials sends exactly Authorization: Bearer <token>" |
| "Resource servers MUST support this method." | MUST | Not applicable | Server-only. |

### §2.2 Form-Encoded Body Parameter

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The client MUST NOT use this method unless all of the following conditions are met:" | MUST NOT | Implemented | The client never sends a token in a body. `AuthorizationTests.swift`: "A request modifier setting Bearer credentials sends exactly Authorization: Bearer <token>" |
| "The content to be encoded in the entity-body MUST consist entirely of ASCII [USASCII] characters." | MUST | Not applicable | Binds a client that sends the token in a form-encoded body, which this client never does. |
| "In particular, this means that the "GET" method MUST NOT be used." | MUST NOT | Not applicable | Binds a client that sends the token in a form-encoded body, which this client never does. |
| "The entity-body MAY include other request-specific parameters, in which case the "access_token" parameter MUST be properly separated from the request-specific parameters using "&" character(s) (ASCII code 38)." | MAY, MUST | Not applicable | Binds a client that sends the token in a form-encoded body, which this client never does. |
| "The "application/x-www-form-urlencoded" method SHOULD NOT be used except in application contexts where participating browsers do not have access to the "Authorization" request header field." | SHOULD NOT | Implemented | The client never sends a token in a body. `AuthorizationTests.swift`: "A request modifier setting Bearer credentials sends exactly Authorization: Bearer <token>" |
| "Resource servers MAY support this method." | MAY | Not applicable | Server-only. |

### §2.3 URI Query Parameter

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The HTTP request URI query can include other request-specific parameters, in which case the "access_token" parameter MUST be properly separated from the request-specific parameters using "&" character(s) (ASCII code 38)." | MUST | Not applicable | Binds a client that sends the token in the query, which this client never does. |
| "Clients using the URI Query Parameter method SHOULD also send a Cache-Control header containing the "no-store" option." | SHOULD | Not applicable | Binds a client that sends the token in the query, which this client never does. |
| "Server success (2XX status) responses to these requests SHOULD contain a Cache-Control header with the "private" option." | SHOULD | Not applicable | Server-only. |
| "Because of the security weaknesses associated with the URI method (see Section 5), including the high likelihood that the URL containing the access token will be logged, it SHOULD NOT be used unless it is impossible to transport the access token in the "Authorization" request header field or the HTTP request entity-body." | SHOULD NOT | Implemented | The client never adds a token to a URL. `AuthorizationTests.swift`: "A request modifier setting Bearer credentials sends exactly Authorization: Bearer <token>" |
| "Resource servers MAY support this method." | MAY | Not applicable | Server-only. |

### §3 The WWW-Authenticate Response Header Field

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If the protected resource request does not include authentication credentials or does not contain an access token that enables access to the protected resource, the resource server MUST include the HTTP "WWW-Authenticate" response header field; it MAY include it in response to other conditions as well." | MUST, MAY | Not applicable | Server-only; a 401's challenges reach the caller on ``HTTPClientError/unauthorized``. |
| "All challenges defined by this specification MUST use the auth-scheme value "Bearer"." | MUST | Not applicable | Server-only; ``Challenge/scheme`` reads it, compared in any case. |
| "This scheme MUST be followed by one or more auth-param values." | MUST | Not applicable | Server-only. |
| "Other auth-param attributes MAY be used as well." | MAY | Not applicable | Server-only; ``Challenge/parameters`` keeps every parameter. |
| "A "realm" attribute MAY be included to indicate the scope of protection in the manner described in HTTP/1.1 [RFC2617]." | MAY | Not applicable | Server-only; ``Challenge/realm`` reads it. `WWWAuthenticateTests.swift`: "RFC 6750 §3's Bearer challenge reads its realm, error and error_description" |
| "The "realm" attribute MUST NOT appear more than once." | MUST NOT | Not applicable | Server-only; a challenge naming a parameter twice throws ``MalformedAuthentication``, as RFC 9110 §11.2's row says. |
| "Use of the "scope" attribute is OPTIONAL." | OPTIONAL | Not applicable | Server-only; ``Challenge/subscript(parameter:)`` reads it. `WWWAuthenticateTests.swift`: "RFC 6750 §3's Bearer challenge reads its realm, error and error_description" |
| "The "scope" attribute MUST NOT appear more than once." | MUST NOT | Not applicable | Server-only; a challenge naming a parameter twice throws ``MalformedAuthentication``, as RFC 9110 §11.2's row says. |
| "If the protected resource request included an access token and failed authentication, the resource server SHOULD include the "error" attribute to provide the client with the reason why the access request was declined." | SHOULD | Not applicable | Server-only; ``Challenge/subscript(parameter:)`` reads it. `WWWAuthenticateTests.swift`: "RFC 6750 §3's Bearer challenge reads its realm, error and error_description" |
| "In addition, the resource server MAY include the "error_description" attribute to provide developers a human-readable explanation that is not meant to be displayed to end-users." | MAY | Not applicable | Server-only; ``Challenge/subscript(parameter:)`` reads it. `WWWAuthenticateTests.swift`: "RFC 6750 §3's Bearer challenge reads its realm, error and error_description" |
| "It also MAY include the "error_uri" attribute with an absolute URI identifying a human-readable web page explaining the error." | MAY | Not applicable | Server-only; ``Challenge/subscript(parameter:)`` reads it as text. |
| "The "error", "error_description", and "error_uri" attributes MUST NOT appear more than once." | MUST NOT | Not applicable | Server-only; a challenge naming a parameter twice throws ``MalformedAuthentication``, as RFC 9110 §11.2's row says. |
| "Values for the "scope" attribute (specified in Appendix A.4 of [RFC6749]) MUST NOT include characters outside the set %x21 / %x23-5B / %x5D-7E for representing scope values and %x20 for delimiters between scope values." | MUST NOT | Not applicable | Server-only; the client reads any value a quoted-string can hold. |
| "Values for the "error" and "error_description" attributes (specified in Appendixes A.7 and A.8 of [RFC6749]) MUST NOT include characters outside the set %x20-21 / %x23-5B / %x5D-7E." | MUST NOT | Not applicable | Server-only; the client reads any value a quoted-string can hold. |
| "Values for the "error_uri" attribute (specified in Appendix A.9 of [RFC6749]) MUST conform to the URI-reference syntax and thus MUST NOT include characters outside the set %x21 / %x23-5B / %x5D-7E." | MUST, MUST NOT | Not applicable | Server-only; the client reads any value a quoted-string can hold. |

### §3.1 Error Codes

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The resource server SHOULD respond with the HTTP 400 (Bad Request) status code." | SHOULD | Not applicable | Server-only. |
| "The resource SHOULD respond with the HTTP 401 (Unauthorized) status code." | SHOULD | Not applicable | Server-only. |
| "The client MAY request a new access token and retry the protected resource request." | MAY | Not applicable | Requesting a new token and retrying is an auth flow, outside the charter (N8); a 401 throws ``HTTPClientError/unauthorized`` carrying its challenges, where an auth layer reads `error="invalid_token"`. |
| "The resource server SHOULD respond with the HTTP 403 (Forbidden) status code and MAY include the "scope" attribute with the scope necessary to access the protected resource." | SHOULD, MAY | Not applicable | Server-only. |
| "If the request lacks any authentication information (e.g., the client was unaware that authentication is necessary or attempted using an unsupported authentication method), the resource server SHOULD NOT include an error code or other error information." | SHOULD NOT | Not applicable | Server-only. |

### §5.2 Threat Mitigation

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Such references MUST be infeasible for an attacker to guess; using a reference may require an extra interaction between a server and the token issuer to resolve the reference to the authorization information." | MUST | Not applicable | Binds the token's issuer. |
| "The token integrity protection MUST be sufficient to prevent the token from being modified." | MUST | Not applicable | Binds the token's issuer. |
| "Restricting the use of the token to a specific scope is also RECOMMENDED." | RECOMMENDED | Not applicable | Binds the token's issuer. |
| "The authorization server MUST implement TLS." | MUST | Not applicable | Binds the authorization server. |
| "To protect against token disclosure, confidentiality protection MUST be applied using TLS [RFC5246] with a ciphersuite that provides confidentiality and integrity protection." | MUST | Missing | A request carrying Bearer credentials goes to an `http` URL as readily as to an `https` one. The ciphersuite is the transport's TLS stack (N3). REST-121 |
| "For those cases where the client is prevented from observing the contents of the token, token encryption MUST be applied in addition to the usage of TLS protection." | MUST | Not applicable | Binds the token's issuer; the client sends the token the caller gives it. |
| "As a further defense against token disclosure, the client MUST validate the TLS certificate chain when making requests to protected resources, including checking the Certificate Revocation List (CRL) [RFC5280]." | MUST | Not applicable | Certificate verification is the transport's TLS stack, configured on the caller's `URLSession` or `HTTPClient` (N3). |
| "Therefore, bearer tokens MUST NOT be stored in cookies that can be sent in the clear." | MUST NOT | Not applicable | Storing tokens is outside the charter (N8); the client stores none. |
| "In such deployments, sufficient measures MUST be employed to ensure confidentiality of the token between the front-end and back-end servers; encryption of the token is one such possible measure." | MUST | Not applicable | Server-only. |
| "To deal with token capture and replay, the following recommendations are made: First, the lifetime of the token MUST be limited; one means of achieving this is by putting a validity time field inside the protected part of the token." | MUST | Not applicable | Binds the token's issuer. |
| "Second, confidentiality protection of the exchanges between the client and the authorization server and between the client and the resource server MUST be applied." | MUST | Missing | Exchanges with the authorization server are OAuth's flow (N8). A request carrying Bearer credentials goes to a resource server's `http` URL as readily as to an `https` one. REST-121 |
| "Furthermore, when presenting the token to a resource server, the client MUST verify the identity of that resource server, as per Section 3.1 of "HTTP Over TLS" [RFC2818]." | MUST | Not applicable | Certificate verification is the transport's TLS stack, configured on the caller's `URLSession` or `HTTPClient` (N3). |
| "Note that the client MUST validate the TLS certificate chain when making these requests to protected resources." | MUST | Not applicable | Certificate verification is the transport's TLS stack, configured on the caller's `URLSession` or `HTTPClient` (N3). |

### §5.3 Summary of Recommendations

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Client implementations MUST ensure that bearer tokens are not leaked to unintended parties, as they will be able to use them to gain access to protected resources." | MUST | Missing (untested) | Credentials print as their scheme alone, configured header fields go only to the base URL's origin, and the URLSession transport drops `Authorization` on a redirect to another origin. `AuthorizationTests.swift`: "Printing credentials, or a field holding them, names the scheme and never the token"; `RESTServiceConfigurationTests.swift`: "An absolute URL to another origin than the base URL's gets none of the configured header fields"; `RESTServiceRedirectTests.swift`: "A redirect to another origin carries none of the configured header fields and no Cookie, Authorization or Proxy-Authorization". No test pins what the AsyncHTTPClient transport sends across an origin change. REST-109 |
| "The client MUST validate the TLS certificate chain when making requests to protected resources." | MUST | Not applicable | Certificate verification is the transport's TLS stack, configured on the caller's `URLSession` or `HTTPClient` (N3). |
| "Clients MUST always use TLS [RFC5246] (https) or equivalent transport security when making requests with bearer tokens." | MUST | Missing | A request carrying Bearer credentials goes to an `http` URL as readily as to an `https` one. REST-121 |
| "Implementations MUST NOT store bearer tokens within cookies that can be sent in the clear (which is the default transmission mode for cookies)." | MUST NOT | Not applicable | Storing tokens is outside the charter (N8); the client stores none. |
| "Implementations that do store bearer tokens in cookies MUST take precautions against cross-site request forgery." | MUST | Not applicable | Storing tokens is outside the charter (N8); the client stores none. |
| "Token servers SHOULD issue short-lived (one hour or less) bearer tokens, particularly when issuing tokens to clients that run within a web browser or other environments where information leakage may occur." | SHOULD | Not applicable | Binds the token's issuer. |
| "Token servers SHOULD issue bearer tokens that contain an audience restriction, scoping their use to the intended relying party or set of relying parties." | SHOULD | Not applicable | Binds the token's issuer. |
| "Bearer tokens SHOULD NOT be passed in page URLs (for example, as query string parameters)." | SHOULD NOT | Implemented | The client never adds a token to a URL. `AuthorizationTests.swift`: "A request modifier setting Bearer credentials sends exactly Authorization: Bearer <token>" |
| "Instead, bearer tokens SHOULD be passed in HTTP message headers or message bodies for which confidentiality measures are taken." | SHOULD | Missing | The token goes in the `Authorization` field, but over `http` as readily as `https`. REST-121 |

## RFC 7616

RFC 7616, HTTP Digest Access Authentication, only as RFC 9110 §11's grammar reads and writes it: a
Digest challenge parses into a ``Challenge`` and its parameters, an `Authentication-Info` into an
``AuthenticationInfo``, and ``Credentials/init(scheme:parameters:)`` sends Digest credentials a
caller has computed. Computing them (hashing, nonces, nonce counts and username hashing) and
choosing among challenges are an auth flow, left to a library built on RESTService (D9) and
outside the charter (N8). Its rows quote the sentences that bind a client or a sender of
credentials; those that bind only servers, proxies and the hash algorithm registry are left out.

### §3.2 Representation of Digest Values

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "To maintain backwards compatibility with [RFC2617], the MD5 algorithm is still supported but NOT RECOMMENDED." | NOT RECOMMENDED | Not applicable | Computing a digest is an auth flow, outside the charter (N8, D9). |

### §3.3 The WWW-Authenticate Response Header Field

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The client can use this list to determine the set of URIs for which the same authentication information may be sent: any URI that has a URI in this list as a prefix (after both have been made absolute) MAY be assumed to be in the same protection space." | MAY | Not applicable | Deciding which requests carry credentials is an auth flow, outside the charter (N8, D9); ``Challenge/subscript(parameter:)`` reads `domain`. |
| "If this parameter is omitted or its value is empty, the client SHOULD assume that the protection space consists of all URIs on the web-origin." | SHOULD | Not applicable | Deciding which requests carry credentials is an auth flow, outside the charter (N8, D9). |
| "This parameter is not meaningful in Proxy-Authenticate header fields, for which the protection space is always the entire proxy; if present, it MUST be ignored." | MUST | Not applicable | Interpreting a Digest challenge is an auth flow, outside the charter (N8, D9); the client reads every parameter and acts on none. |
| "A string of data, specified by the server, that SHOULD be returned by the client unchanged in the Authorization header field of subsequent requests with URIs in the same protection space." | SHOULD | Not applicable | Said of `opaque`. Building Digest credentials is an auth flow, outside the charter (N8, D9). |
| "If stale is false, or anything other than true, or the stale parameter is not present, the username and/or password are invalid, and new values MUST be obtained." | MUST | Not applicable | Obtaining credentials is an auth flow, outside the charter (N8, D9). |
| "If the algorithm is not understood, the challenge SHOULD be ignored (and a different one used, if there is more than one)." | SHOULD | Not applicable | Choosing a challenge is an auth flow, outside the charter (N8, D9); ``WWWAuthenticate/challenges`` keeps them all, in order. |
| "This parameter MUST be used by all implementations." | MUST | Not applicable | Said of `qop`. Building Digest credentials is an auth flow, outside the charter (N8, D9). |
| "Unrecognized options MUST be ignored." | MUST | Not applicable | Said of `qop`'s options. Interpreting a Digest challenge is an auth flow, outside the charter (N8, D9). |

### §3.4 The Authorization Header Field

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Its value MUST be one of the alternatives the server indicated it supports in the WWW-Authenticate header field." | MUST | Not applicable | Said of `qop`. Building Digest credentials is an auth flow, outside the charter (N8, D9). |
| "This parameter MUST be used by all implementations." | MUST | Not applicable | Said of `cnonce`. Building Digest credentials is an auth flow, outside the charter (N8, D9). |
| "This parameter MUST be used by all implementations." | MUST | Not applicable | Said of `nc`. Building Digest credentials is an auth flow, outside the charter (N8, D9). |
| "This OPTIONAL parameter is used by the client to indicate that the username has been hashed." | OPTIONAL | Not applicable | Said of `userhash`. Building Digest credentials is an auth flow, outside the charter (N8, D9). |
| "For historical reasons, a sender MUST only generate the quoted string syntax for the following parameters: username, realm, nonce, uri, response, cnonce, and opaque." | MUST | Implemented | Digest ``Credentials/init(scheme:parameters:)`` sends username, realm, nonce, uri, response, cnonce and opaque as quoted-strings whatever their values. `AuthorizationTests.swift`: "Digest credentials serialize as RFC 7616 §3.9.1's example does: username, realm, uri, nonce, cnonce, response and opaque quoted, algorithm, nc and qop bare" and "Digest's username, realm, nonce, uri, response, cnonce and opaque are quoted even when their values are tokens, in any case of the scheme and name (RFC 7616 §3.4)" |
| "For historical reasons, a sender MUST NOT generate the quoted string syntax for the following parameters: algorithm, qop, and nc." | MUST NOT | Implemented | Their values are tokens, and a parameter whose value is a token is serialized as one. ``AuthenticationParameter``. `AuthorizationTests.swift`: "Parameters serialize as tokens when they are, quoted otherwise, and a realm always quoted" |

### §3.4.4 Username Hashing

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If the client supports the userhash parameter, and the userhash parameter value in the WWW-Authentication header field is set to "true", then the client MUST calculate a hash of the username after any other hash calculation and include the userhash parameter with the value of "true" in the Authorization header field." | MUST | Not applicable | Computing a digest is an auth flow, outside the charter (N8, D9). |

### §3.4.6 Various Considerations

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "This MAY be "*", an "absolute-URI", or an "absolute-path" as specified in Section 2.7 of [RFC7230], but it MUST agree with the request-target." | MAY, MUST | Not applicable | Said of `uri`. Building Digest credentials is an auth flow, outside the charter (N8, D9). |
| "In particular, it MUST be an "absolute-URI" if the request-target is an "absolute-URI"." | MUST | Not applicable | Said of `uri`. Building Digest credentials is an auth flow, outside the charter (N8, D9). |

### §3.5 The Authentication-Info and Proxy-Authentication-Info Header Fields

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If the nextnonce field is present, the client SHOULD use it when constructing the Authorization header field for its next request." | SHOULD | Not applicable | Building Digest credentials is an auth flow, outside the charter (N8, D9); ``AuthenticationInfo`` reads `nextnonce`. |
| "For historical reasons, the nc value MUST be exactly 8 hexadecimal digits." | MUST | Not applicable | Building Digest credentials is an auth flow, outside the charter (N8, D9). |

### §3.6 Digest Operation

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A client SHOULD remember the username, password, nonce, nonce count, and opaque values associated with an authentication session to use to construct the Authorization header field in future requests within that protection space." | SHOULD | Not applicable | Storing credentials is outside the charter (N8, D9). |
| "The Authorization header field MAY be included preemptively; doing so improves server efficiency and avoids extra round trips for authentication challenges." | MAY | Not applicable | A Digest response is computed for each request, an auth flow outside the charter (N8, D9). |

### §3.7 Security Protocol Negotiation

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "When the client receives the first challenge, it SHOULD use the first challenge it supports, unless a local policy dictates otherwise." | SHOULD | Not applicable | Choosing a challenge is an auth flow, outside the charter (N8, D9); ``WWWAuthenticate/challenges`` keeps them all, in order. |

### §3.8 Proxy-Authenticate and Proxy-Authorization

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "The client/proxy MUST then reissue the request with a Proxy-Authorization header field, with parameters as specified for the Authorization header field in Section 3.4 above." | MUST | Not applicable | Repeating a request with credentials is an auth flow, outside the charter (N8); a 407 throws ``HTTPClientError/proxyAuthenticationRequired`` carrying its challenges. |

### §5.1 Limitations

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "If Digest Authentication is being used, it SHOULD be over a secure channel like HTTPS [RFC2818]." | SHOULD | Not applicable | Binds the service that chooses Digest; the caller picks the scheme of the URLs it sends credentials to. |

### §5.6 Weakness Created by Multiple Authentication Schemes

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A user agent MUST choose to use the strongest auth-scheme it understands and request credentials from the user based upon that challenge." | MUST | Not applicable | Choosing a challenge and asking for credentials are an auth flow, outside the charter (N8); ``WWWAuthenticate/challenges`` keeps every challenge for an auth layer to choose from. |

### §5.8 Man-in-the-Middle Attacks

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "For this reason, the client SHOULD always use the strongest scheme that it understands from the choices offered." | SHOULD | Not applicable | Choosing a challenge is an auth flow, outside the charter (N8); ``WWWAuthenticate/challenges`` keeps every challenge for an auth layer to choose from. |

## RFC 8187

RFC 8187, Indicating Character Encoding and Language for HTTP Header Field Parameters, as
``WebLink/title`` decodes a Link's `title*` (RFC 8288 §3.4.1), the one ext-value the client reads.
A `title*` that can't be decoded gives way to `title`, as RFC 8288 §3.4.2 allows. Digest's
`username*` (RFC 7616 §3.4) is part of computed credentials, outside the charter (N8). Its rows of
kind Rule quote what a recipient follows.

### §3.2 Parameter Value Character Encoding and Language Information

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Thus, recipients implementing this specification MUST support the "UTF-8" character encoding [RFC3629]." | MUST | Implemented | `HeaderFields/Links/WebLink.swift`. `WebLinksTests.swift`: "title* is decoded from RFC 8187's encoding, as RFC 8288 §3.5's example has it"; `WebLinksTests.swift`: "title* wins over title, in either order" |

### §3.2.1 Definition

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `ext-value = charset "'" [ language ] "'" value-chars` | ABNF | Implemented | `HeaderFields/Links/WebLink.swift`. `WebLinksTests.swift`: "title* is decoded from RFC 8187's encoding, as RFC 8288 §3.5's example has it"; `WebLinksTests.swift`: "A title* that can't be decoded falls back to title" |
| `charset = "UTF-8" / mime-charset` | ABNF | Implemented | `UTF-8` in any case is decoded; any other charset gives way to `title`. `WebLinksTests.swift`: "title* wins over title, in either order"; `WebLinksTests.swift`: "A title* that can't be decoded falls back to title" |
| `mime-charset = 1*mime-charsetc` | ABNF | Implemented | Extension character encodings are reserved for future use (§3.2.1), so a `title*` in one, such as `ISO-8859-1`, gives way to `title`. `WebLinksTests.swift`: "A title* that can't be decoded falls back to title" |
| mime-charsetc = ALPHA / DIGIT / "\!" / "\#" / "$" / "%" / "\&" / "+" / "-" / "^" / "\_" / "\`" / "{" / "}" / "~" | ABNF | Implemented | The charset runs to the first `'`, and any but `UTF-8` gives way to `title`. `WebLinksTests.swift`: "A title* that can't be decoded falls back to title" |
| `language = <Language-Tag, see [RFC5646], Section 2.1>` | ABNF | Missing | The language is skipped as any run of letters, digits and `-`, so a `title*` whose language is `a--b` or `abcdefghi` is decoded; one holding `_` gives way to `title`. See the RFC 5646 rows. REST-124 |
| `value-chars = *( pct-encoded / attr-char )` | ABNF | Implemented | `HeaderFields/Links/WebLink.swift`. `WebLinksTests.swift`: "title* is decoded from RFC 8187's encoding, as RFC 8288 §3.5's example has it"; `WebLinksTests.swift`: "A title* that can't be decoded falls back to title" |
| `pct-encoded = "%" HEXDIG HEXDIG` | ABNF | Implemented | A `%` without two hexadecimal digits after it gives way to `title`. `WebLinksTests.swift`: "title* is decoded from RFC 8187's encoding, as RFC 8288 §3.5's example has it"; `WebLinksTests.swift`: "A title* that can't be decoded falls back to title" |
| attr-char = ALPHA / DIGIT / "\!" / "\#" / "$" / "\&" / "+" / "-" / "." / "^" / "\_" / "\`" / "\|" / "~" | ABNF | Implemented | A token character other than `*`, `'` and `%`; a `*` in the value gives way to `title`. `WebLinksTests.swift`: "A title* that can't be decoded falls back to title" |
| "The value part of an extended parameter (ext-value) is a token that consists of three parts:" (1) "the REQUIRED character encoding name (charset)," | REQUIRED | Implemented | A `title*` without one, such as `''a`, gives way to `title`. `WebLinksTests.swift`: "A title* that can't be decoded falls back to title" |
| "The value part of an extended parameter (ext-value) is a token that consists of three parts:" (2) "the OPTIONAL language information (language), and" | OPTIONAL | Implemented | A `title*` is decoded with a language or without one. `WebLinksTests.swift`: "title* is decoded from RFC 8187's encoding, as RFC 8288 §3.5's example has it"; `WebLinksTests.swift`: "title* wins over title, in either order" |
| "Note that both character encoding names and language tags are restricted to the US-ASCII coded character set and are matched case-insensitively (see Section 2.3 of [RFC2978] and Section 2.1.1 of [RFC5646])." | Rule | Implemented | The charset is compared in any case, so `utf-8` is `UTF-8`; the language is never compared. `WebLinksTests.swift`: "title* wins over title, in either order" |
| "Producers MUST use the "UTF-8" ([RFC3629]) character encoding." | MUST | Not applicable | Binds producers; the client generates no ext-value, and serializes a `title*` it read as it was received. |
| "Note: Recipients should be prepared to handle encoding errors, such as malformed or incomplete percent escape sequences, or non-decodable octet sequences, in a robust manner." | Rule | Implemented | A `title*` that can't be decoded is ignored, the first strategy the note lists, and `title` is used. `WebLinksTests.swift`: "A title* that can't be decoded falls back to title" |

### §3.2.2 Historical Notes

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "For backwards compatibility with RFC 2231, the encoding defined by this specification deviates from common parameter syntax in that the quoted-string notation is not allowed." | Rule | Deviates | A `title*` sent as a quoted-string is unquoted and then decoded, as RFC 8288 Appendix B.3's non-normative algorithm does; no test pins it. `HeaderFields/Links/WebLinks.swift`. REST-123 |

### §3.2.3 Examples

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Also note that HEXDIG allows both lowercase and uppercase characters, so recipients must understand both, and that the language information is optional, while the character encoding is not." | Rule | Implemented | `%c3%a4` and `%C2%A3` both decode. `WebLinksTests.swift`: "title* is decoded from RFC 8187's encoding, as RFC 8288 §3.5's example has it"; `WebLinksTests.swift`: "title* wins over title, in either order" |

### §4.2 Error Handling

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "This specification suggests that a parameter using the extended syntax takes precedence." | Rule | Implemented | ``WebLink/title`` prefers a decoded `title*` to `title`, in either order. `WebLinksTests.swift`: "title* wins over title, in either order" |

## RFC 4648

RFC 4648, The Base16, Base32, and Base64 Data Encodings, as Basic credentials use base64 (§4):
``Credentials/basic(userID:password:)`` encodes with Foundation's `base64EncodedString()` and
``Credentials/userPass`` decodes with `Data(base64Encoded:)`, given no options. A token68 holds the
characters of both base64 and base64url (§5) and is sent as written; the client decodes no other
token68. Base32 and base16 (§§6–8) aren't used. Besides its key-word sentences, its rows of kind
Rule quote the encoding steps of §4 and §5.

### §3.1 Line Feeds in Encoded Data

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Implementations MUST NOT add line feeds to base-encoded data unless the specification referring to this document explicitly directs base encoders to add line feeds after a specific number of characters." | MUST NOT | Implemented | ``Credentials/basic(userID:password:)`` encodes with `base64EncodedString()`, which adds no line feeds, on macOS and Linux alike. `AuthorizationTests.swift`: "Basic credentials for a long user-pass encode with no line feeds (RFC 4648 §3.1)" |

### §3.2 Padding of Encoded Data

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Implementations MUST include appropriate pad characters at the end of encoded data unless the specification referring to this document explicitly states otherwise." | MUST | Implemented | `Aladdin:open sesame` encodes to `QWxhZGRpbjpvcGVuIHNlc2FtZQ==`. `AuthorizationTests.swift`: "Basic credentials encode RFC 7617's examples, ASCII and UTF-8" |

### §3.3 Interpretation of Non-Alphabet Characters in Encoded Data

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Implementations MUST reject the encoded data if it contains characters outside the base alphabet when interpreting base-encoded data, unless the specification referring to this document explicitly states otherwise." | MUST | Implemented | `Data(base64Encoded:)` without `ignoreUnknownCharacters` refuses `-` and `.`, which a token68 may hold, so ``Credentials/userPass`` throws ``MalformedAuthentication``. `AuthorizationTests.swift`: "Basic credentials that don't decode to a user-pass throw MalformedAuthentication when read" |
| "Furthermore, such specifications MAY ignore the pad character, "=", treating it as non-alphabet data, if it is present before the end of the encoded data." | MAY | Not applicable | Binds the authors of specifications that use base64. |
| "If more than the allowed number of pad characters is found at the end of the string (e.g., a base 64 string terminated with "==="), the excess pad characters MAY also be ignored." | MAY | Not applicable | Binds the authors of specifications that use base64, as the sentence before it does; RFC 7617 states no such exception. |

### §3.5 Canonical Encoding

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "These pad bits MUST be set to zero by conforming encoders, which is described in the descriptions on padding below." | MUST | Implemented | `test:123£` encodes to `dGVzdDoxMjPCow==`, whose `w` ends in four zero bits. `AuthorizationTests.swift`: "Basic credentials encode RFC 7617's examples, ASCII and UTF-8" |
| "In some environments, the alteration is critical and therefore decoders MAY chose to reject an encoding if the pad bits have not been set to zero." | MAY | Implemented | ``Credentials/userPass`` takes the other choice the clause allows: Foundation's decoder accepts non-zero pad bits on macOS and Linux alike, so `YTp=` reads as `YTo=` does. `AuthorizationTests.swift`: "Basic credentials whose pad bits aren't zero decode as the canonical encoding does, on every platform (RFC 4648 §3.5)" |

### §4 Base 64 Encoding

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "Each 6-bit group is used as an index into an array of 64 printable characters." | Rule | Implemented | `AuthorizationTests.swift`: "Basic credentials encode RFC 7617's examples, ASCII and UTF-8"; `AuthenticationPropertyTests.swift`: "Any user-id without a colon and any password encode as Basic credentials and decode back" |
| "When fewer than 24 input bits are available in an input group, bits with value zero are added (on the right) to form an integral number of 6-bit groups." | Rule | Implemented | `AuthorizationTests.swift`: "Basic credentials encode RFC 7617's examples, ASCII and UTF-8" |
| "Padding at the end of the data is performed using the '=' character." | Rule | Implemented | `AuthorizationTests.swift`: "Basic credentials encode RFC 7617's examples, ASCII and UTF-8"; `AuthorizationTests.swift`: "A token68 parses whole, = padding included" |

### §5 Base 64 Encoding with URL and Filename Safe Alphabet

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "This encoding is technically identical to the previous one, except for the 62:nd and 63:rd alphabet character, as indicated in Table 2." | Rule | Implemented | A token68 holds `-` and `_` as well as `+` and `/`, so a Bearer token in either alphabet is sent as written; Basic decodes base64 alone and refuses `-`. `AuthorizationTests.swift`: "Bearer credentials hold the token as their token68, padding included"; `AuthorizationTests.swift`: "Basic credentials that don't decode to a user-pass throw MalformedAuthentication when read" |

## RFC 5646

RFC 5646, Tags for Identifying Languages, only for the language an RFC 8187 ext-value carries:
its well-formedness (§2.1, §2.2.9) and case (§2.1.1), which a recipient can check without the
registry. The client skips a `title*`'s language and doesn't return it. The rest of RFC 5646 (the
IANA Language Subtag Registry, valid tags, and choosing, extending and matching tags) binds the
registry and those who assign tags, so it doesn't apply. A `Content-Language` field's tags are
RFC 9110 §8.5's rows.

### §2.1 Syntax

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| `Language-Tag = langtag / privateuse / grandfathered` | ABNF | Missing | A `title*`'s language is skipped as any run of letters, digits and `-`, unchecked against this rule. REST-124 |
| `langtag = language ["-" script] ["-" region] *("-" variant) *("-" extension) ["-" privateuse]` | ABNF | Missing | Unchecked, as for `Language-Tag`. REST-124 |
| `language = 2*3ALPHA ["-" extlang] / 4ALPHA / 5*8ALPHA` | ABNF | Missing | Unchecked, as for `Language-Tag`. REST-124 |
| `extlang = 3ALPHA *2("-" 3ALPHA)` | ABNF | Missing | Unchecked, as for `Language-Tag`. REST-124 |
| `script = 4ALPHA` | ABNF | Missing | Unchecked, as for `Language-Tag`. REST-124 |
| `region = 2ALPHA / 3DIGIT` | ABNF | Missing | Unchecked, as for `Language-Tag`. REST-124 |
| `variant = 5*8alphanum / (DIGIT 3alphanum)` | ABNF | Missing | Unchecked, as for `Language-Tag`. REST-124 |
| `extension = singleton 1*("-" (2*8alphanum))` | ABNF | Missing | Unchecked, as for `Language-Tag`. REST-124 |
| `singleton = DIGIT / %x41-57 / %x59-5A / %x61-77 / %x79-7A` | ABNF | Missing | Unchecked, as for `Language-Tag`. REST-124 |
| `privateuse = "x" 1*("-" (1*8alphanum))` | ABNF | Missing | Unchecked, as for `Language-Tag`. REST-124 |
| `grandfathered = irregular / regular` | ABNF | Missing | Unchecked, as for `Language-Tag`. REST-124 |
| `irregular = "en-GB-oed" / "i-ami" / "i-bnn" / "i-default" / "i-enochian" / "i-hak" / "i-klingon" / "i-lux" / "i-mingo" / "i-navajo" / "i-pwn" / "i-tao" / "i-tay" / "i-tsu" / "sgn-BE-FR" / "sgn-BE-NL" / "sgn-CH-DE"` | ABNF | Missing | Unchecked, as for `Language-Tag`. REST-124 |
| `regular = "art-lojban" / "cel-gaulish" / "no-bok" / "no-nyn" / "zh-guoyu" / "zh-hakka" / "zh-min" / "zh-min-nan" / "zh-xiang"` | ABNF | Missing | Unchecked, as for `Language-Tag`. REST-124 |
| `alphanum = (ALPHA / DIGIT)` | ABNF | Implemented | A language holds only letters and digits between its hyphens; `e_n` gives way to `title`. `HeaderFields/Links/WebLink.swift`. `WebLinksTests.swift`: "A title* that can't be decoded falls back to title" |
| "All subtags have a maximum length of eight characters." | Rule | Missing | A `title*` whose language has a subtag of nine letters or more is decoded. REST-124 |
| "Whitespace is not permitted in a language tag." | Rule | Missing (untested) | A space or tab isn't a language character, so a `title*` whose language holds one gives way to `title`; only a quoted-string `title*` can carry one, and no test sends it. REST-124 |
| "Language tags MAY be used in documents and applications that use other encodings, so long as these encompass the relevant part of the US-ASCII repertoire." | MAY | Not applicable | Binds documents and applications that choose an encoding; RFC 8187 restricts a tag to US-ASCII. |

### §2.1.1 Formatting of Language Tags

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "At all times, language tags and their subtags, including private use and extensions, are to be treated as case insensitive: there exist conventions for the capitalization of some of the subtags, but these MUST NOT be taken to carry meaning." | MUST NOT | Missing (untested) | The language is skipped in any case and nothing reads it, but no test sends one in capitals. REST-124 |
| "The format of subtags in the registry is RECOMMENDED as the form to use in language tags." | RECOMMENDED | Not applicable | Binds those who write tags; the client writes none. |
| "Implementers SHOULD specify a locale-neutral casing operation to ensure that case folding of subtags does not produce this value, which is illegal in language tags." | SHOULD | Not applicable | Binds implementations that fold a tag's case; the client folds none. |

### §2.2.9 Classes of Conformance

| Clause | Kind | Status | Evidence |
|---|---|---|---|
| "A tag is considered "well-formed" if it conforms to the ABNF (Section 2.1)." | Rule | Missing | A `title*`'s language isn't checked for well-formedness. REST-124 |
