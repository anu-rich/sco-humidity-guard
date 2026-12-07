Include %occInclude

/// The recorded weather answers in data/weather, served instead of the network in fixture and
/// replay modes and when both services are down.
Class HGuard.Weather.Files
{

ClassMethod Read(file As %String, source As %String, origin As %String, response As HGuard.Weather.ForecastResponse) As %Status
{
	set path = ##class(HGuard.Setup).Home()_"data/weather/"_file
	if '##class(%File).Exists(path) quit $$$ERROR($$$GeneralError, "Recorded weather file not found: "_path)
	set stream = ##class(%Stream.FileCharacter).%New()
	set stream.TranslateTable = "UTF8"
	set sc = stream.LinkToFile(path)
	if $$$ISERR(sc) quit sc
	set sc = response.Body.CopyFrom(stream)
	if $$$ISERR(sc) quit sc
	set response.Source = source, response.Origin = origin, response.Location = "data/weather/"_file
	quit $$$OK
}

}
