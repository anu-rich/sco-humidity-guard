Include %occInclude

/// Field-level audit trail for SCO data, the InterSystems Ideas portal idea DPI-I-978 "Audit Trail
/// History at the Field Level": for chosen fields (<class>HGuard.Audit.Watch</class>) it keeps who
/// changed a value, when, from what to what and why, and the Humidity Guard page shows it without SQL.
/// <ul>
/// <li><b>Changes Humidity Guard makes</b> go through <method>Change</method>: it reads the old value,
/// writes the new one (through SCO's Data API; with SQL for the setup values and the replay's reset), reads it back and records
/// the change with the user, the channel and the reason, including the SCO issue and the decision it
/// carries out.</li>
/// <li><b>Changes made elsewhere</b> (SCO's Data API, SQL, another application) are found by
/// <method>Scan</method>, which compares every watched field with its last known value; the production
/// runs it every minute (HGuard Field Audit) and the REST API before it answers. By default IRIS keeps no user for
/// such a change and SCO's tables cannot take triggers without changing SCO's classes, so these entries
/// say "Outside Humidity Guard" with the user left empty.</li>
/// </ul>
/// Last known values: ^HGuard.AuditSnap(object, field, uid); ^HGuard.AuditSnap(object, field) holds the
/// time the first scan took them.
Class HGuard.Audit.Trail
{

/// The value of a field of one record ("" when it is null); <var>found</var> is 0 when there is no such record.
ClassMethod Value(object As %String, field As %String, uid As %String, Output found As %Boolean) As %String
{
	set found = 0
	if '##class(HGuard.Audit.Watch).SqlNames(object, field, .table, .column) quit ""
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT "_column_" AS v FROM "_table_" WHERE uid = ?", uid)
	if (rs.%SQLCODE < 0) || 'rs.%Next() quit ""
	set found = 1
	quit ..Clean(rs.%GetData(1))
}

/// Change one field of one SCO record and record it. <var>via</var> is "api" (SCO's Data API, PATCH) or
/// "sql". <var>context</var> holds who, channel, reason, issue, decision, window. <var>result</var>
/// returns {changed, from, to, http}. Nothing is written or recorded when the value is already right.
ClassMethod Change(object As %String, uid As %String, field As %String, value As %String, via As %String = "api", context As %DynamicObject = "", Output result As %DynamicObject) As %Status
{
	set sc = $$$OK, result = {"changed":false, "from":"", "to":"", "http":""}
	if '$isobject(context) set context = {}
	if '##class(HGuard.Audit.Watch).Valid(object, field, .why) quit $$$ERROR($$$GeneralError, why)
	lock +^HGuard.AuditSnap:10
	set locked = $test
	try {
		set old = ..Value(object, field, uid, .found)
		if 'found $$$ThrowStatus($$$ERROR($$$GeneralError, "No "_object_" with uid "_uid))
		set result.from = old
		if old = value {
			set result.to = old
		} else {
			if via = "api" {
				set path = ##class(HGuard.Util.SCORest).Prefix()_"/scdata/v1/"_..ApiPath(object)_"/"_uid
				set body = {}
				do body.%Set(field, value)
				set code = ##class(HGuard.Util.SCORest).Call("PATCH", path, body.%ToJSON(), .answer, .error)
				set result.http = code
				if code '= 200 $$$ThrowStatus($$$ERROR($$$GeneralError, "SCO's Data API answered HTTP "_code_" to PATCH "_path_": "_$extract($select(answer '= "":answer, 1:error), 1, 300)))
			} else {
				do ##class(HGuard.Audit.Watch).SqlNames(object, field, .table, .column)
				set rs = ##class(%SQL.Statement).%ExecDirect(, "UPDATE "_table_" SET "_column_" = ? WHERE uid = ?", $select(value = "":"", 1:value), uid)
				if rs.%SQLCODE < 0 $$$ThrowStatus($$$ERROR($$$GeneralError, "UPDATE "_object_"."_field_": SQLCODE "_rs.%SQLCODE_" "_rs.%Message))
			}
			set new = ..Value(object, field, uid)
			if new '= value $$$ThrowStatus($$$ERROR($$$GeneralError, object_" "_uid_": "_field_" is '"_new_"' after the change, not '"_value_"'"))
			do ..Record(object, uid, field, old, new, context, 0)
			set result.to = new
			do result.%Set("changed", 1, "boolean")
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	if locked lock -^HGuard.AuditSnap
	quit sc
}

/// Save one change and remember the new value as the last known one.
ClassMethod Record(object As %String, uid As %String, field As %String, old As %String, new As %String, context As %DynamicObject, detected As %Boolean = 0)
{
	set c = ##class(HGuard.Audit.FieldChange).%New()
	set c.ObjectName = object, c.ObjectId = uid, c.Field = field
	set c.OldValue = $extract(old, 1, 1000), c.NewValue = $extract(new, 1, 1000)
	set c.ChangedAt = $zdatetime($ztimestamp, 3), c.ClockAt = ##class(HGuard.Humidity.Clock).Now(##class(HGuard.Visitor.Warehouse).SiteOf(uid))
	set c.ChangedBy = context.who, c.Channel = context.channel, c.Reason = $extract(context.reason, 1, 2000)
	set c.IssueUid = context.issue, c.Decision = context.decision, c.WindowUid = context.window, c.Detected = detected
	$$$ThrowOnError(c.%Save())
	set ^HGuard.AuditSnap(object, field, uid) = new
}

/// Compare every watched field with its last known value and record what changed outside Humidity
/// Guard. The first scan of a field only takes its values. Returns the number of changes found (or -1
/// when another scan was running).
ClassMethod Scan(Output detected As %Integer) As %Status
{
	set sc = $$$OK, detected = 0
	lock +^HGuard.AuditSnap:2
	if '$test set detected = -1 quit $$$OK
	try {
		set context = {"who":"", "channel":"Outside Humidity Guard", "reason":"Changed outside Humidity Guard (through SCO's Data API, SQL or another application) and noticed by comparison with the last known value; by default IRIS keeps no user for it."}
		set watches = ##class(%SQL.Statement).%ExecDirect(, "SELECT ObjectName, Field FROM HGuard_Audit.Watch WHERE Enabled = 1")
		while watches.%Next() {
			set object = watches.ObjectName, field = watches.Field
			continue:'##class(HGuard.Audit.Watch).Valid(object, field)
			do ##class(HGuard.Audit.Watch).SqlNames(object, field, .table, .column)
			set baseline = ($get(^HGuard.AuditSnap(object, field)) = "")
			kill seen
			set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, "_column_" AS v FROM "_table)
			if rs.%SQLCODE < 0 continue
			while rs.%Next() {
				set uid = rs.%GetData(1), v = ..Clean(rs.%GetData(2))
				continue:uid=""
				set seen(uid) = 1
				if baseline {
					set ^HGuard.AuditSnap(object, field, uid) = v
					continue
				}
				if '$data(^HGuard.AuditSnap(object, field, uid)) {
					if v '= "" {
						set context.reason = "New "_object_" record noticed by the audit scan (created outside Humidity Guard)."
						do ..Record(object, uid, field, "", v, context, 1)
						set detected = detected + 1
					} else {
						set ^HGuard.AuditSnap(object, field, uid) = v
					}
					continue
				}
				if ^HGuard.AuditSnap(object, field, uid) '= v {
					set context.reason = "Changed outside Humidity Guard (through SCO's Data API, SQL or another application) and noticed by comparison with the last known value; by default IRIS keeps no user for it."
					do ..Record(object, uid, field, ^HGuard.AuditSnap(object, field, uid), v, context, 1)
					set detected = detected + 1
				}
			}
			if baseline {
				set ^HGuard.AuditSnap(object, field) = $zdatetime($ztimestamp, 3)
				continue
			}
			set uid = ""
			for {
				set uid = $order(^HGuard.AuditSnap(object, field, uid), 1, last)
				quit:uid=""
				continue:$data(seen(uid))
				set context.reason = "The "_object_" record was deleted outside Humidity Guard."
				do ..Record(object, uid, field, last, "", context, 1)
				kill ^HGuard.AuditSnap(object, field, uid)
				set detected = detected + 1
			}
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	lock -^HGuard.AuditSnap
	quit sc
}

/// The records of a visitor's copy of the warehouse (<class>HGuard.Visitor.Warehouse</class>) as they are now, so that
/// the scan does not take them for changes made elsewhere.
ClassMethod Known(copy As %Integer)
{
	set watches = ##class(%SQL.Statement).%ExecDirect(, "SELECT ObjectName, Field FROM HGuard_Audit.Watch WHERE ObjectName IN ('Location', 'ProductInventory', 'SupplyShipment', 'SupplyShipmentLine')")
	while watches.%Next() {
		set object = watches.ObjectName, field = watches.Field
		continue:'##class(HGuard.Audit.Watch).SqlNames(object, field, .table, .column)
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, "_column_" AS v FROM "_table_" WHERE uid LIKE ?", "%."_copy)
		while rs.%Next() { set ^HGuard.AuditSnap(object, field, rs.%GetData(1)) = ..Clean(rs.%GetData(2)) }
	}
}

/// A visitor's copy of the warehouse is gone: forget the last known values of its records.
ClassMethod Forget(copy As %Integer)
{
	set object = ""
	for {
		set object = $order(^HGuard.AuditSnap(object))
		quit:object=""
		set field = ""
		for {
			set field = $order(^HGuard.AuditSnap(object, field))
			quit:field=""
			set uid = ""
			for {
				set uid = $order(^HGuard.AuditSnap(object, field, uid))
				quit:uid=""
				if ##class(HGuard.Visitor.Warehouse).Number(uid) = copy kill ^HGuard.AuditSnap(object, field, uid)
			}
		}
	}
}

/// The condition that picks the entries of one warehouse: the records of a visitor's copy, or those that are in no
/// copy; the products belong to all.
ClassMethod Of(site As %String) As %String [ Private ]
{
	set copy = ##class(HGuard.Visitor.Warehouse).Number(site)
	quit $select(copy:"(ObjectId LIKE '%."_copy_"' OR ObjectName = 'Product')", 1:"NOT (ObjectId %PATTERN '1.E1"".""1.9N')")
}

/// Recent changes, newest first, as JSON. <var>filter</var> may hold object, uid, field, issue, site (the
/// warehouse, default the original), and hideSetup (true leaves out the initial values written at setup).
ClassMethod Changes(filter As %DynamicObject = "", limit As %Integer = 50) As %DynamicArray
{
	if '$isobject(filter) set filter = {}
	set where = " WHERE "_..Of(filter.site), args = 0
	for key = "object:ObjectName", "uid:ObjectId", "field:Field", "issue:IssueUid" {
		set value = filter.%Get($piece(key, ":", 1))
		continue:value=""
		set where = where_" AND "_$piece(key, ":", 2)_" = ?", args = args + 1, args(args) = value
	}
	if filter.hideSetup set where = where_" AND Channel <> 'Setup'"
	set limit = $select((limit > 0) && (limit <= 500):limit\1, 1:50)
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP "_limit_" ID FROM HGuard_Audit.FieldChange"_where_" ORDER BY ID DESC", args...)
	set out = []
	while rs.%Next() {
		set c = ##class(HGuard.Audit.FieldChange).%OpenId(rs.ID)
		continue:'$isobject(c)
		set item = c.ToJSON()
		set item.record = ..Describe(c.ObjectName, c.ObjectId, .labels)
		set item.fieldLabel = ..FieldLabel(c.ObjectName, c.Field)
		do out.%Push(item)
	}
	quit out
}

/// How many entries of a warehouse were written at setup (the initial values from the own dataset).
ClassMethod SetupCount(site As %String = "") As %Integer
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM HGuard_Audit.FieldChange WHERE Channel = 'Setup' AND "_..Of(site))
	quit $select(rs.%Next():+rs.n, 1:0)
}

/// Lots of a site that a damp-air decision moved and that are still where it put them:
/// [{uid, record, from, to, issueUid, changedAt}], for the page's "move back" buttons.
ClassMethod MovedForDamp(site As %String) As %DynamicArray
{
	set out = []
	set sql = "SELECT ObjectId, ID FROM HGuard_Audit.FieldChange WHERE ObjectName = 'ProductInventory' AND Field = 'storageZone' AND "_..Of(site)_" ORDER BY ID DESC"
	set rs = ##class(%SQL.Statement).%ExecDirect(, sql)
	while rs.%Next() {
		continue:$data(latest(rs.ObjectId))
		set latest(rs.ObjectId) = rs.ID
	}
	set uid = ""
	for {
		set uid = $order(latest(uid), 1, id)
		quit:uid=""
		set c = ##class(HGuard.Audit.FieldChange).%OpenId(id)
		continue:'$isobject(c)
		continue:(c.Decision = "")||(c.OldValue = "")
		set check = ##class(%SQL.Statement).%ExecDirect(, "SELECT storageZone FROM SC_Data.ProductInventory WHERE uid = ? AND siteLocationId = ?", uid, site)
		continue:'check.%Next()
		continue:check.storageZone'=c.NewValue
		do out.%Push({"uid":(uid), "record":(..Describe("ProductInventory", uid)), "from":(c.OldValue), "to":(c.NewValue), "issueUid":(c.IssueUid), "changedAt":(c.ChangedAt)})
	}
	quit out
}

/// A readable name for a record: the product and lot of an inventory record, the product and supplier
/// of a delivery line, the name of a product.
ClassMethod Describe(object As %String, uid As %String, ByRef cache) As %String
{
	if $data(cache(object, uid), label) quit label
	set label = object_" "_uid
	try {
		if object = "ProductInventory" {
			set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT p.name AS name FROM SC_Data.ProductInventory i LEFT JOIN SC_Data.Product p ON p.uid = i.productId WHERE i.uid = ?", uid)
			if rs.%Next() set label = rs.name_", lot "_$extract(uid, 1, 8)
		} elseif object = "SupplyShipmentLine" {
			set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT p.name AS name, sup.name AS supplier, l.supplyShipmentId AS shipment FROM SC_Data.SupplyShipmentLine l LEFT JOIN SC_Data.Product p ON p.uid = l.productId LEFT JOIN SC_Data.SupplyShipment s ON s.uid = l.supplyShipmentId LEFT JOIN SC_Data.Supplier sup ON sup.uid = s.supplierId WHERE l.uid = ?", uid)
			if rs.%Next() set label = rs.name_", delivery "_$extract(rs.shipment, 1, 8)_" from "_rs.supplier
		} elseif object = "Product" {
			set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT name FROM SC_Data.Product WHERE uid = ?", uid)
			if rs.%Next() set label = rs.name
		}
	} catch {}
	set cache(object, uid) = label
	quit label
}

/// The label of a watched field, or object.field.
ClassMethod FieldLabel(object As %String, field As %String) As %String
{
	set w = ##class(HGuard.Audit.Watch).FieldKeyOpen(object, field)
	quit $select($isobject(w) && (w.Label '= ""):w.Label, 1:object_"."_field)
}

/// The path of an object in SCO's Data API, for example productinventories.
ClassMethod ApiPath(object As %String) As %String
{
	set lower = $zconvert(object, "L")
	if $extract(lower, *) = "y" quit $extract(lower, 1, *-1)_"ies"
	quit lower_"s"
}

/// SQL values as text: null and the SQL empty string both become "".
ClassMethod Clean(value As %String) As %String
{
	quit $select(value = $char(0):"", 1:value)
}

}
