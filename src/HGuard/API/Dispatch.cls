Include %occInclude

/// Web application /hguard: the status page under /ui/ and the REST API under /api/v1/
/// (<class>HGuard.API.V1</class>). Both sit in one web application so that one browser login
/// covers the page and the API calls it makes.
Class HGuard.API.Dispatch Extends HGuard.API.Base
{

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
<Route Url="/" Method="GET" Call="Home"/>
<Route Url="/ui" Method="GET" Call="Home"/>
<Route Url="/ui/" Method="GET" Call="UIIndex"/>
<Route Url="/ui/:file" Method="GET" Call="UIFile"/>
<Map Prefix="/api/v1" Forward="HGuard.API.V1"/>
</Routes>
}

/// Redirect to the status page.
ClassMethod Home() As %Status
{
	set %response.Status = "302 Found"
	do %response.SetHeader("Location", %request.Application_"ui/")
	quit $$$OK
}

/// The status page.
ClassMethod UIIndex() As %Status
{
	quit ..UIFile("index.html")
}

/// One file of the installed web/ folder. Only plain file names are served (no paths).
ClassMethod UIFile(file As %String) As %Status
{
	if '$match(file, "[A-Za-z0-9_-][A-Za-z0-9_.-]{0,99}") || (file [ "..") {
		quit ..Fail(..#HTTP404NOTFOUND, "Not found")
	}
	set path = ##class(HGuard.Setup).Home()_"web/"_file
	if '##class(%File).Exists(path) quit ..Fail(..#HTTP404NOTFOUND, "Not found: "_file)
	set ext = $zconvert($piece(file, ".", *), "L")
	set %response.ContentType = $case(ext, "html":"text/html", "js":"text/javascript", "css":"text/css",
		"svg":"image/svg+xml", "png":"image/png", "ico":"image/x-icon", "json":"application/json",
		"txt":"text/plain", :"application/octet-stream")
	set %response.CharSet = $select($listfind($listbuild("html", "js", "css", "svg", "json", "txt"), ext):"utf-8", 1:"")
	set %response.NoCharSetConvert = 1
	set stream = ##class(%Stream.FileBinary).%New()
	set sc = stream.LinkToFile(path)
	if $$$ISERR(sc) quit ..Fail(..#HTTP500INTERNALSERVERERROR, $system.Status.GetErrorText(sc))
	quit stream.OutputToDevice()
}

}
