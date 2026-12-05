# IDL: Grammar, Wire Format, Evolution & Generated Rust

The compiler (`silica-idlc`) and runtime (`silica-idl-rt`) implement this specification verbatim. Where this document is silent on an externally visible choice, decide it, test it, and record it here.

## 1. Files & Naming

- One UTF-8 protocol file per protocol under `idl/protocols/`: protocol `a.b.Name` lives in `protocols/a/b/name.idl` (last segment `snake_case`).
- `//` line comments; `///` doc comments attach to the following protocol, item, field, or variant and flow into generated code and docs.
- Identifiers: `[A-Za-z_][A-Za-z0-9_]*`. Methods, fields, variants: `snake_case`; structs, enums: `CamelCase`; protocol segments: `snake_case` except final `CamelCase`. Rust keywords and reserved generated names are compile errors.
- Integers: decimal or `0x` hex.

## 2. Grammar & Semantic Rules

```text
file     = doc* "protocol" pname "version" int "{" item* "}"
pname    = ident ("." ident)*
item     = doc* (method | reserved | scopes | struct | enum)
scopes   = "scopes" "{" scope ("," scope)* ","? "}"
scope    = doc* ident "=" int
method   = ident "@" int "(" fields? ")" "->" "(" fields? ")" ("error" ident)? ("requires" scope_expr)? ("deprecated" string_lit?)? ";"
scope_expr = scope_term ("|" scope_term)*
scope_term = ident ("&" ident)*
reserved = "reserved" "@" int ";"
struct   = "struct" ident "{" fields? "}"
enum     = "enum" ident ":" ("u8" | "u16" | "u32") "{" variant ("," variant)* ","? "}"
variant  = doc* ident "=" int
fields   = field ("," field)* ","?
field    = doc* ident ":" type
type     = "u8" | "u16" | "u32" | "u64" | "i8" | "i16" | "i32" | "i64" | "bool"
         | "string" | "bytes" | "array" "<" type ">" | "option" "<" type ">"
         | "cap" ("<" objtype ">")? | "endpoint" "<" pname ">" | ident
objtype  = "Untyped" | "CapSpace" | "Thread" | "AddressSpace" | "Frame" | "Endpoint"
         | "Notification" | "SchedContext" | "Hw" | "Vcpu"
```

Compile-time rules (file:line:col errors):
- `version` is `1..=u32::MAX`. Method ordinals are `1..=u32::MAX`, unique, never equal to a `reserved` ordinal (explicit ordinals survive pre-`stable` removals).
- At most one `scopes` block per protocol; scope names are unique `snake_case` with unique bit positions `0..=63`; every scope named in a method's `requires` clause must be declared in `scopes`.
- Unique names within each scope; unique enum values fitting declared width; `error` names an enum of the protocol; no recursive structs.
- `endpoint<P>` must resolve within the compiled file set.
- **No capability inside `array<T>` at any depth** (`cap`, `cap<T>`, `endpoint<P>`, or `option`/struct containing one): capabilities travel out-of-band in encoding order and array views decode without owning moved capabilities. Use up to four `option<cap<T>>` fields.
- Call/reply only; async events use long-poll methods or `cap<Notification>` + shared `cap<Frame>` rings.

## 3. Wire Format

All integers are little-endian, unaligned, no padding (one forward pass, zero allocation, trivial to fuzz).

**Header (16 bytes):**

| Offset | Type | Field |
| --- | --- | --- |
| 0 | `u32` | Method ordinal (non-zero, except `0` in `malformed_request` reply when request lacked one) |
| 4 | `u16` | Flags: bit 0 = reply; bits 1..15 must be 0 (else malformed) |
| 6 | `u16` | Status: `0` in requests; reply status below |
| 8 | `u32` | Sender protocol version (informational; never reject on version) |
| 12 | `u32` | Payload byte length (`16 + payload_len == message.len()` exactly) |

**Reply statuses:** `0 ok` (result field list), `1 error` (error enum as 1-field list), `2 unknown_method` (empty), `3 malformed_request` (empty), `4 reply_too_large` (empty), `5 unknown_field` (empty; unknown request field/enum value, nothing executed), `6 permission_denied` (empty; caller badge lacks required scope, nothing executed). Others are malformed.

**Value encoding:**
- **Field list (params, results, struct):** `u32` body length + fields in declaration order, truncated after the last non-default field (canonical: trailing defaults are never written).
- **Primitives:** fixed-width LE (`i*` two's complement); `bool` is `0` or `1`; enum is its declared width.
- **`string` / `bytes`:** `u32` byte length + bytes (`string` must be valid UTF-8).
- **`array<T>`:** `u32` element count + elements.
- **`option<T>`:** `0` (absent) or `1` followed by `T`.
- **`cap` / `cap<T>` / `endpoint<P>`:** 1-byte index (`0, 1, 2, ...` strictly in encoding order) into the kernel message's sideband capability list. Every transferred capability must be referenced once (`UnusedCap` otherwise). Capabilities **move** (not `Clone`). Decoding checks `Capability::object_type()`: `cap<T>` requires `Some("T")`, `endpoint<P>` requires `Some("Endpoint")`, `cap` accepts any; `None` fails closed (`CapTypeUntold`).

**Limits:** max `8000` bytes including header (1000 IPC words, a two-page IPC buffer: a 4 KiB page of data and its call in one message; more uses `cap<Frame>`), max `4` capabilities, max nesting depth `32`. Raising limits is additive; lowering is not.
**Total decoding:** zero panics, zero allocations (views borrow input); reject counts exceeding remaining bytes before iterating.

### 3.1 Normative Known-Answer Vectors (`sample.Echo`, version 1)

Hand-derived from section 3 and enforced by `idl/idlc/tests/wire_vectors.rs` and `transport.rs`:
- **V1 (`echo` req `"hi"`, 26 B):** `01 00 00 00 00 00 00 00 01 00 00 00 0a 00 00 00 06 00 00 00 02 00 00 00 68 69`
- **V2 (`echo` ok reply `""`, 20 B):** `01 00 00 00 01 00 00 00 01 00 00 00 04 00 00 00 00 00 00 00`
- **V3 (`echo_records` req, 94 B):** `02 00 00 00 00 00 00 00 01 00 00 00 4e 00 00 00 4a 00 00 00 01 00 00 00 42 00 00 00 01 01 12 56 34 de bc 9a 78 08 07 06 05 04 03 02 01 fe d4 fe 90 ee fe ff fb ff ff ff ff ff ff ff 02 00 00 00 c3 a9 02 00 00 00 00 ff 02 00 00 00 01 00 00 00 78 00 00 00 00 01 88 77 66 55 44 33 22 11`
- **V4 (`echo_records` error `EchoError::Empty`, 24 B):** `02 00 00 00 01 00 01 00 01 00 00 00 08 00 00 00 04 00 00 00 01 00 00 00`
- **V5 (`echo_caps` req, 3 caps, 24 B):** `03 00 00 00 00 00 00 00 01 00 00 00 08 00 00 00 04 00 00 00 00 01 01 02`
- **V6 (`echo_caps` reply, 2 caps, 23 B):** `03 00 00 00 01 00 00 00 01 00 00 00 07 00 00 00 03 00 00 00 00 00 01`
- **V7 (`unknown_method` ord 9, 16 B):** `09 00 00 00 01 00 02 00 01 00 00 00 00 00 00 00`
- **V8 (`reply_too_large` ord 1, 16 B):** `01 00 00 00 01 00 04 00 01 00 00 00 00 00 00 00`
- **V9 (`unknown_field` ord 1, 16 B):** `01 00 00 00 01 00 05 00 01 00 00 00 00 00 00 00`

## 4. Evolution & Skew Semantics

New versions may only:
1. Add methods (new ordinals), structs, or enums; change doc comments.
2. Append fields at the end of a param/result/struct list **only if** the field has a default (`0`, `false`, empty `string`/`bytes`/`array`, absent `option`, enum with `= 0`, or struct of defaults) **and** carries no capability at any depth (older decoders cannot account for skipped capability indices).
3. Add non-zero enum variants (never add `= 0` to an existing enum that lacked one, or trailing-default omission breaks older decoders).

Never rename, reorder, retype, change an ordinal/enum width/error type, or decrease `version` (`version` must increase on any non-doc change). Enforced by `silica-idlc check-compat <old> <new>` and `tools/check-protocols.sh`. Before M9, staged retirement (`--retire`) allows replacing a method with `reserved @N` and removing structs/enums; protocol files are never deleted.

**Asymmetric skew (security-first):**
- **Replies:** unknown trailing fields are skipped; unknown enum values decode to `Unknown(raw)`; missing trailing fields take defaults.
- **Requests:** unknown trailing fields and unknown enum values are **rejected** with `unknown_field` (nothing executed) so an older server never ignores a newer client's restriction/limit. Because encoders omit trailing defaults, newer clients using only old behavior remain wire-identical.

## 5. Transport Contract

Native IPC puts exact byte length in the IPC label, pads the final word with zeros, and verifies `label <= buf.len() && label <= 8000` against kernel-delivered words before copying.

Uniform `TransportError` variants on `CallError<E>`:
- `revoked`: endpoint cap invalid or revoked mid-call
- `peer_gone`: provider exited/restarted mid-call
- `cancelled`: caller cancelled pending call
- `too_large`: request exceeds section 3 limits (caps dropped before send)
- `malformed_reply` / `malformed_request` / `unknown_method` / `reply_too_large` / `unknown_field` / `permission_denied`

Every method doc must state retry safety after `peer_gone`/`cancelled`; every protocol doc states `revoked`/`peer_gone`/`cancelled` behavior.

## 6. Generated Rust Contract (`silica-idlc` + `silica-idl-rt`)

- `silica-idl-rt` is `#![no_std]`, zero `alloc`, `#![forbid(unsafe_code)]`; generated code depends only on `core` and `silica-idl-rt`, built at compile time by consumers (never checked in).
- **Type mapping:** primitives as themselves; `string` -> `&'a str`; `bytes` -> `&'a [u8]`; `array<T>` -> `silica_idl_rt::Array<'a, T>` (internally `NoCap`); `option<T>` -> `Option<T>`; capabilities -> generic `C: Capability` (non-`Clone`). Types carry `'a`/`C` only when needed.
- **Enums:** `CamelCase` variants + final `Unknown(raw)`, `from_raw`, `raw`.
- **Scopes & protocol marker:** `pub struct Protocol;`, `pub type TypedEndpoint<C> = silica_idl_rt::TypedEndpoint<Protocol, C>;`, and `pub mod scope` (`UPPER_SNAKE_CASE` `u64` bitmasks) when `scopes` is declared.
- **Methods:** `MRequest` and `MReply` with `ORDINAL`, `encoded_len(&self) -> usize`, `encode_message` (two-phase: `encode(&self, e)` then `move_caps(self, caps)` by value), `decode_message(msg, caps: CapList<C>)` (takes `CapList` by value, drops unused caps). Deprecated methods emit `#[deprecated]` on client methods.
- **Client / Server / Dispatch:**
  - `Client<T: Transport<C>, C>` wraps `ClientCore` (`From<T>`), whose message buffer is the transport's `Transport::Message` (`Inline`: in the client; Silica's `Channel`: pooled), returning `Result<MReply, CallError<E>>`; `BorrowedClient<'b, T, C>` wraps `BorrowedClientCore` using a caller-supplied `&'b mut [u8]` buffer.
  - `Server<C>` has one method per protocol method returning `MReply` or `Result<MReply, E>`; `CallerServer<C>` receives `Caller` and returns `ReplyOrPark<...>`.
  - `dispatch(server, request, caps, reply, reply_caps) -> usize` and `dispatch_scoped(server, caller, ...)` are infallible (returning `permission_denied` when `requires` fails); their `reply` is any `ReplyBuf` (a byte slice, or the transport's IPC buffer), asked for only after the method returns, so a reply is written where the kernel takes it from; `dispatch_with_caller(server, caller, ...) -> DispatchResult` handles `ReplyOrPark::Park` -> `DispatchResult::Parked`.
- **Module & reserved names:** file `<segments_snake>.rs`, module `<last_segment_snake>`, constants `NAME` and `VERSION`. Rejects structs/enums named `BorrowedClient`, `C`, `CallerServer`, `Client`, `Protocol`, `S`, `Server`, `T`, `TypedEndpoint`, or colliding with `MRequest`/`MReply`, duplicate `CamelCase` variants, or variant `unknown`.
