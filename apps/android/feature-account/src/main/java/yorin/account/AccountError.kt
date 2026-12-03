package yorin.account

/** Why an account call failed, with a message the UI can show. */
sealed class AccountError(message: String) : Exception(message) {
    /** The session is gone (401, a refused refresh token): sign in again. */
    class SignedOut : AccountError("You were signed out. Sign in again.")

    /** No network, a timeout, or a busy server (429, 5xx): try again later. */
    class Network(message: String) : AccountError(message)

    /** The server refused the request. */
    class Api(val status: Int, message: String) : AccountError(message)

    class Invalid(message: String) : AccountError(message)

    class Expired(message: String) : AccountError(message)
}
