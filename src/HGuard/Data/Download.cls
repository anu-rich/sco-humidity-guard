Include %occInclude

/// Downloads the contest dataset at setup, as the contest organisers asked, instead of shipping it in
/// the repository or the IPM package.
/// <p>The files, the repository, the pinned commit and the SHA-256 of every file are listed in
/// data/contest/dataset.json. Each file is fetched from GitHub over HTTPS, checked against its size and
/// SHA-256, and only then written to the installed data folder, where
/// <class>HGuard.Data.Loader</class> loads it. A file already there with the right SHA-256 is not
/// fetched again. When a file cannot be fetched or does not match, the setup stops with a message that
/// says which file, from where, and why.</p>
Class HGuard.Data.Download
{

/// Attempts per file before giving up.
Parameter ATTEMPTS = 3;

/// Folder of the installed dataset: &lt;mgr&gt;/hguard/data/contest/.
ClassMethod Folder() As %String
{
	quit ##class(HGuard.Setup).Home()_"data/contest/"
}

/// The manifest data/contest/dataset.json.
ClassMethod Manifest() As %DynamicObject
{
	set stream = ##class(%Stream.FileCharacter).%New()
	set stream.TranslateTable = "UTF8"
	$$$ThrowOnError(stream.LinkToFile(..Folder()_"dataset.json"))
	quit {}.%FromJSON(stream)
}

/// Download and check every file of the manifest. <var>fetched</var> returns how many files were
/// downloaded now (0 when all were already there).
ClassMethod Run(Output fetched As %Integer, verbose As %Boolean = 1) As %Status
{
	set sc = $$$OK, fetched = 0
	try {
		set manifest = ..Manifest(), dir = ..Folder()
		set iter = manifest.files.%GetIterator()
		while iter.%GetNext(.k, .file) {
			set name = $piece(file.path, "/", *), path = dir_name
			if ..Matches(path, file) continue
			set url = manifest.download_file.path, why = ""
			for attempt = 1:1:..#ATTEMPTS {
				set why = ..Fetch(url, file, path)
				quit:why=""
				if verbose write "  ", name, ": ", why, $select(attempt < ..#ATTEMPTS:"; trying again", 1:""), !
				hang:attempt<..#ATTEMPTS 3
			}
			if why '= "" {
				$$$ThrowStatus($$$ERROR($$$GeneralError, "Cannot download the contest dataset: "_name_" from "_url_": "_why_". The setup fetches the dataset from "_manifest.repository_" (commit "_$extract(manifest.commit, 1, 7)_") and needs internet access to raw.githubusercontent.com. Nothing was loaded."))
			}
			set fetched = fetched + 1
		}
		if verbose write "  ", manifest.files.%Size(), " files checked against data/contest/dataset.json (SHA-256), ", fetched, " downloaded from ", manifest.repository, " at commit ", $extract(manifest.commit, 1, 7), !
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// One download: "" when the file was fetched, matched and written, otherwise why not.
ClassMethod Fetch(url As %String, file As %DynamicObject, path As %String) As %String
{
	set why = ""
	try {
		set request = ##class(%Net.HttpRequest).%New()
		set request.Server = $piece($piece(url, "://", 2), "/", 1)
		set request.Https = 1
		set request.SSLConfiguration = ##class(HGuard.Setup).#TLSCONFIG
		set request.Timeout = 60
		set request.UserAgent = "sco-humidity-guard/0.1"
		// the bytes as GitHub serves them, without character set translation, so the SHA-256 compares
		set request.ReadRawMode = 1
		set sc = request.Get("/"_$piece($piece(url, "://", 2), "/", 2, *))
		if $$$ISERR(sc) return $system.Status.GetErrorText(sc)
		set response = request.HttpResponse
		if response.StatusCode '= 200 return "HTTP "_response.StatusCode
		set data = response.Data
		if '$isobject(data) {
			set text = data, data = ##class(%Stream.TmpBinary).%New()
			do data.Write(text)
		}
		if data.Size '= file.bytes return "got "_data.Size_" bytes, expected "_file.bytes
		set hash = ..SHA256(data)
		if hash '= file.sha256 return "SHA-256 "_hash_" does not match "_file.sha256
		set out = ##class(%Stream.FileBinary).%New()
		$$$ThrowOnError(out.LinkToFile(path))
		do data.Rewind()
		$$$ThrowOnError(out.CopyFrom(data))
		$$$ThrowOnError(out.%Save())
		if '..Matches(path, file) set why = "the written file does not match"
	} catch ex {
		set why = $select(ex.%IsA("%Exception.StatusException"):$system.Status.GetErrorText(ex.AsStatus()), 1:ex.DisplayString())
	}
	quit why
}

/// True when the file exists with the size and SHA-256 of the manifest.
ClassMethod Matches(path As %String, file As %DynamicObject) As %Boolean
{
	if '##class(%File).Exists(path) quit 0
	set stream = ##class(%Stream.FileBinary).%New()
	if $$$ISERR(stream.LinkToFile(path)) quit 0
	if stream.Size '= file.bytes quit 0
	quit ..SHA256(stream) = file.sha256
}

/// Lower-case hex SHA-256 of a stream.
ClassMethod SHA256(stream As %Stream.Object) As %String
{
	do stream.Rewind()
	set raw = $system.Encryption.SHAHashStream(256, stream, .sc)
	$$$ThrowOnError(sc)
	set hex = ""
	for i = 1:1:$length(raw) {
		set hex = hex_$zconvert($translate($justify($zhex($ascii(raw, i)), 2), " ", "0"), "L")
	}
	quit hex
}

/// The installed files checked against the manifest: [{file, ok}].
ClassMethod Check() As %DynamicArray
{
	set out = []
	try {
		set manifest = ..Manifest(), iter = manifest.files.%GetIterator()
		while iter.%GetNext(.k, .file) {
			set name = $piece(file.path, "/", *), item = {"file":(name)}
			do item.%Set("ok", ..Matches(..Folder()_name, file), "boolean")
			do out.%Push(item)
		}
	} catch {}
	quit out
}

}
