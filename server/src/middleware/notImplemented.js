const { AppError } = require('../errors');

// Placeholder for endpoints planned in docs/backend-implementation-plan.md
module.exports = (_req, _res, next) => next(new AppError(501, 'NOT_IMPLEMENTED'));
