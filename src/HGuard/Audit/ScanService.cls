/// Business service on a timer (Ens.InboundAdapter, CallInterval): runs the field-level audit scan
/// (<method>HGuard.Audit.Trail.Scan</method>), which records watched fields changed outside Humidity
/// Guard. Changes it finds are written to the production's event log as well.
Class HGuard.Audit.ScanService Extends Ens.BusinessService
{

Parameter ADAPTER = "Ens.InboundAdapter";

Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
	set sc = ##class(HGuard.Audit.Trail).Scan(.detected)
	if $$$ISOK(sc) && (detected > 0) $$$LOGINFO("Field audit: "_detected_" change(s) made outside Humidity Guard recorded")
	quit sc
}

}
