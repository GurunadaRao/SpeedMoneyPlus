class AppError extends Error {
  // `extra` is merged into the JSON error body (e.g. { cooldownUntil }).
  constructor(status, code, message, extra) {
    super(message || code);
    this.status = status;
    this.code = code;
    this.extra = extra;
  }
}
module.exports = { AppError };
