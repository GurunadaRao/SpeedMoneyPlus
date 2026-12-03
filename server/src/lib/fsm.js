// Tiny finite-state-machine helper: table = { STATE: { event: 'NEXT_STATE' } }.
// A state with no outgoing events is terminal. Lookups use hasOwn, so events like "constructor" never match.
const { AppError } = require('../errors');

function defineFsm(table) {
  const next = (state, event) =>
    Object.hasOwn(table, state) && Object.hasOwn(table[state], event) ? table[state][event] : null;
  return {
    next,
    assert(state, event) {
      const to = next(state, event);
      if (!to) throw new AppError(409, 'ILLEGAL_TRANSITION', undefined, { from: state, event });
      return to;
    },
    isTerminal: (state) => !Object.hasOwn(table, state) || Object.keys(table[state]).length === 0,
  };
}

module.exports = { defineFsm };
