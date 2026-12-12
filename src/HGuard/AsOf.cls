/// The as-of date: the one "today" that every calculation in this application uses.
/// <p>The contest dataset is a snapshot taken on Friday 2026-12-11, so that is the default.
/// The setting is a date (YYYY-MM-DD) or the word <code>today</code> (the container's clock).
/// It is set from the <code>AS_OF_DATE</code> environment variable each time the container starts
/// (see <class>HGuard.Setup</class>), with <method>Set</method>, or with <code>PUT /api/v1/as-of</code>.</p>
/// <p>Day arithmetic is in calendar days: <method>DaysLeft</method> of a lot is the number of days from
/// the as-of date to the date part of its expiration timestamp. A lot is <b>Expired</b> when it has
/// 0 days left or fewer, <b>TooSoonToShip</b> with 1 to <method>ShipWindowDays</method> days left (the
/// contest's "within the next 3 weeks"), and <b>OkToShip</b> after that.</p>
/// <p>IRIS BI cubes that depend on the as-of date declare <code>Parameter ASOFDEPENDENT = 1;</code>;
/// <method>Refresh</method> rebuilds them whenever the effective date changes.</p>
Class HGuard.AsOf
{

/// Default setting: the dataset snapshot date.
Parameter DEFAULT = "2026-12-11";

/// Days before expiry within which a lot is too close to its expiration date to ship.
Parameter SHIPWINDOWDAYS = 21;

/// The stored setting: "YYYY-MM-DD" or "today".
ClassMethod Setting() As %String
{
	set value = $get(^HGuard.Config("asOf"))
	quit $select(..Resolve(value) '= "":value, 1:..#DEFAULT)
}

/// The effective as-of date as YYYY-MM-DD. <var>override</var>, when it is a valid setting, wins over
/// the stored one (used for one-off what-if queries).
ClassMethod Date(override As %String = "") As %String [ SqlName = AsOfDate, SqlProc ]
{
	set date = ..Resolve(override)
	quit $select(date '= "":date, 1:..Resolve(..Setting()))
}

/// The effective as-of date in $HOROLOG day format.
ClassMethod Horolog(override As %String = "") As %Integer
{
	quit $zdateh(..Date(override), 3)
}

/// The start of the as-of day as an ODBC timestamp (YYYY-MM-DD 00:00:00).
ClassMethod Timestamp(override As %String = "") As %String
{
	quit ..Date(override)_" 00:00:00"
}

/// Days within which a lot is too close to expiry to ship.
ClassMethod ShipWindowDays() As %Integer
{
	quit ..#SHIPWINDOWDAYS
}

/// Turn a setting into a YYYY-MM-DD date: a valid calendar date is returned as is, "today" becomes the
/// current date of the server; anything else returns "".
ClassMethod Resolve(value As %String) As %String
{
	set value = $zconvert($zstrip(value, "<>W"), "L")
	if value = "today" quit $zdate($horolog, 3)
	if value '? 4N1"-"2N1"-"2N quit ""
	set h = $zdateh(value, 3, , , , , , , -1)
	quit $select(h = -1:"", 1:$zdate(h, 3))
}

/// $HOROLOG date of a date or timestamp value: ODBC text, a %Date (days) or a %PosixTime logical value.
ClassMethod ToHorolog(value As %String) As %String
{
	if value = "" quit ""
	if value ? 4N1"-"2N1"-"2N.E quit ..DayNumber($extract(value, 1, 10))
	if value ? 1.6N quit +value
	if value ? .1"-"1.N {
		set odbc = ""
		try { set odbc = ##class(%Library.PosixTime).LogicalToOdbc(value) } catch {}
		quit $select(odbc = "":"", 1:..DayNumber($extract(odbc, 1, 10)))
	}
	quit ""
}

/// $HOROLOG day number of a YYYY-MM-DD date, or "" when it is not a valid date.
ClassMethod DayNumber(date As %String) As %String [ Private ]
{
	set h = $zdateh(date, 3, , , , , , , -1)
	quit $select(h = -1:"", 1:h)
}

/// Calendar days from the as-of date to the date of <var>value</var> (negative when it is earlier).
/// SQL: <code>HGuard.AsOfDaysLeft(expirationDate)</code> or <code>HGuard.AsOfDaysLeft(expirationDate, '2026-12-20')</code>.
ClassMethod DaysLeft(value As %String, override As %String = "") As %Integer [ SqlName = AsOfDaysLeft, SqlProc ]
{
	set h = ..ToHorolog(value)
	quit $select(h = "":"", 1:h - ..Horolog(override))
}

/// Expiry status of a lot: Expired, TooSoonToShip, OkToShip, or NoExpiryDate.
/// SQL: <code>HGuard.AsOfExpiryStatus(expirationDate)</code>.
ClassMethod ExpiryStatus(value As %String, override As %String = "") As %String [ SqlName = AsOfExpiryStatus, SqlProc ]
{
	set left = ..DaysLeft(value, override)
	if left = "" quit "NoExpiryDate"
	quit $select(left <= 0:"Expired", left <= ..ShipWindowDays():"TooSoonToShip", 1:"OkToShip")
}

/// Store a new setting ("YYYY-MM-DD" or "today") and rebuild the cubes that depend on it.
ClassMethod Set(value As %String, Output rebuilt As %String) As %Status
{
	set rebuilt = ""
	if ..Resolve(value) = "" quit $$$ERROR($$$GeneralError, "Not a valid as-of date: '"_value_"'. Use YYYY-MM-DD or 'today'.")
	set ^HGuard.Config("asOf") = $zconvert($zstrip(value, "<>W"), "L")
	quit ..Refresh(0, .rebuilt)
}

/// IRIS BI cubes whose class declares ASOFDEPENDENT = 1, as a $LIST of cube names.
ClassMethod DependentCubes() As %List
{
	set list = ""
	do ##class(%DeepSee.Utils).%GetCubeList(.cubes, "cubes", 1)
	set key = $order(cubes(""))
	while key '= "" {
		set flag = 0
		try {
			set cls = ##class(%DeepSee.Utils).%GetCubeClass(key)
			if cls '= "" set flag = +$parameter(cls, "ASOFDEPENDENT")
		} catch {}
		// the list node is $lb(name, caption, ...); the subscript is the name in upper case
		if flag set list = list_$listbuild($listget($get(cubes(key)), 1, key))
		set key = $order(cubes(key))
	}
	quit list
}

/// Rebuild every as-of dependent cube whose last build used another date (all of them when
/// <var>force</var> is 1). <var>rebuilt</var> returns the rebuilt cube names, comma separated.
ClassMethod Refresh(force As %Boolean = 0, Output rebuilt As %String) As %Status
{
	set sc = $$$OK, rebuilt = "", date = ..Date()
	set cubes = ..DependentCubes(), ptr = 0
	while $listnext(cubes, ptr, cube) {
		if 'force && ($get(^HGuard.Config("asOfBuilt", $zconvert(cube, "U"))) = date) continue
		set sc1 = ##class(%DeepSee.Utils).%BuildCube(cube, 0, 0)
		// queries may be answered from the result cache, which is kept under the cube's name in upper case
		if $$$ISOK(sc1) set sc1 = ##class(%DeepSee.Query.Engine).%ClearCache($zconvert(cube, "U"))
		if $$$ISERR(sc1) {
			set sc = $$$ADDSC(sc, sc1)
			continue
		}
		set ^HGuard.Config("asOfBuilt", $zconvert(cube, "U")) = date
		set rebuilt = rebuilt_$select(rebuilt = "":"", 1:",")_cube
	}
	quit sc
}

}
