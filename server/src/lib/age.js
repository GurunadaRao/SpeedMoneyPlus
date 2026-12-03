// Age in whole years on today's date in India (IST), from a `YYYY-MM-DD` date of birth; null if malformed.
// One definition for onboarding (who may sign up) and loan applications (who may borrow), so they never disagree.
function ageOn(dob, now = new Date()) {
  if (typeof dob !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(dob)) return null;
  const today = new Date(now.getTime() + 330 * 60_000).toISOString().slice(0, 10); // IST
  return Number(today.slice(0, 4)) - Number(dob.slice(0, 4)) - (today.slice(5) < dob.slice(5) ? 1 : 0);
}

module.exports = { ageOn };
