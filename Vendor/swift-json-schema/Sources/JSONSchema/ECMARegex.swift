import JavaScriptCore

/// ECMA-262 matching with Unicode semantics. JS objects never cross threads.
public struct ECMARegex: Sendable {
  private let pattern: String
  public init?(_ pattern: String) {
    guard let context = JSContext(),
      let constructor = context.objectForKeyedSubscript("RegExp"),
      constructor.construct(withArguments: [pattern, "u"]) != nil,
      context.exception == nil
    else { return nil }
    self.pattern = pattern
  }
  public func matches(_ string: String) -> Bool {
    guard let context = JSContext(),
      let regex = context.objectForKeyedSubscript("RegExp")?.construct(withArguments: [pattern, "u"])
    else { return false }
    return regex.invokeMethod("test", withArguments: [string])?.toBool() == true
  }
}
