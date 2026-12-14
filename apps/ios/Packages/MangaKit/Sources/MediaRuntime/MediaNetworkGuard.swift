import SourceRuntime

/// The network guard now lives in SourceRuntime (`NetworkGuard`) so novel plugins share it; media keeps its name.
public typealias MediaNetworkGuard = NetworkGuard
