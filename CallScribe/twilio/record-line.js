/**
 * CallScribe recording line: a Twilio Function.
 *
 * Point your Twilio number's "A call comes in" setting at this function.
 * When your iPhone calls the number, it answers, says "Ready." (only you
 * hear it), then silently records everything until you hang up. Merge it
 * into any call and the whole conversation is recorded. Nobody else on the
 * call hears a beep, music or announcement.
 *
 * Environment variables (Functions > your service > Environment Variables):
 *   ALLOWED_CALLERS  Your cell number in E.164 form, e.g. +16125550100.
 *                    Comma-separate several. Any other caller is rejected,
 *                    so strangers can't run up your Twilio bill.
 *   READY_MESSAGE    Optional. What you hear when the line connects.
 *                    Defaults to "Ready." Set it to "off" for silence.
 */
exports.handler = function (context, event, callback) {
  const twiml = new Twilio.twiml.VoiceResponse();

  const allowed = (context.ALLOWED_CALLERS || '')
    .split(',')
    .map((n) => n.trim())
    .filter(Boolean);
  if (allowed.length > 0 && !allowed.includes(event.From)) {
    twiml.reject();
    return callback(null, twiml);
  }

  // The other person isn't on the line yet (new call) or is on hold
  // (call already in progress), so only you hear this.
  const ready = (context.READY_MESSAGE ?? 'Ready.').trim();
  if (ready && ready.toLowerCase() !== 'off') {
    twiml.say(ready);
  }

  // A one-person conference that records everything it hears: no beeps,
  // no hold music, no announcements. It ends when you hang up.
  twiml.dial({ timeLimit: 14400 }).conference(
    {
      record: 'record-from-start',
      beep: false,
      startConferenceOnEnter: true,
      endConferenceOnExit: true,
      waitUrl: '',
      trim: 'do-not-trim',
    },
    `callscribe-${event.CallSid}`
  );

  return callback(null, twiml);
};
