/// What a poll did.
Class HGuard.Weather.PollResponse Extends Ens.Response
{

Property Clock As %String(MAXLEN = 30);

Property Mode As %String(MAXLEN = 20);

Property Level As %String(MAXLEN = 20);

Property Source As %String(MAXLEN = 40);

Property Note As %String(MAXLEN = 500);

Property Readings As %Integer;

Property WindowUid As %String(MAXLEN = 128);

}
