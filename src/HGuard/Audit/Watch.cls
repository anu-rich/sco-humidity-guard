Include %occInclude

/// A field of an SCO data model object whose history is kept (the field-level audit trail, see
/// <class>HGuard.Audit.Trail</class>). The list is chosen on the Humidity Guard page or with
/// <code>PUT /hguard/api/v1/audit/fields</code>; any field of an SC.Data object that has a uid can be
/// watched, standard or custom.
Class HGuard.Audit.Watch Extends %Persistent
{

/// SCO data model object, for example ProductInventory (class SC.Data.ProductInventory).
Property ObjectName As %String(MAXLEN = 64) [ Required ];

/// Property of that object, for example storageZone.
Property Field As %String(MAXLEN = 64) [ Required ];

Property Label As %String(MAXLEN = 100);

Property Enabled As %Boolean [ InitialExpression = 1 ];

/// Real time (UTC) and user of the last change to this entry.
Property ChangedAt As %TimeStamp;

Property ChangedBy As %String(MAXLEN = 128);

Index FieldKey On (ObjectName, Field) [ Unique ];

/// The fields watched from the start: what Humidity Guard changes itself (a lot's zone, the receiving
/// zone of a delivery line), what its analysis depends on (the products' humidity limits) and a lot's
/// quantity.
ClassMethod Defaults() As %DynamicArray
{
	quit [
		{"object":"ProductInventory", "field":"storageZone", "label":"Zone of a lot"},
		{"object":"ProductInventory", "field":"quantity", "label":"Units in a lot"},
		{"object":"SupplyShipmentLine", "field":"receivingZone", "label":"Receiving zone of a delivery line"},
		{"object":"Product", "field":"criticalHumidity", "label":"Critical humidity of a product"},
		{"object":"Product", "field":"humiditySensitivity", "label":"Humidity sensitivity of a product"}
	]
}

/// Create the default watches that do not exist yet (harmless to repeat; a watch switched off stays off).
ClassMethod EnsureDefaults() As %Status
{
	set sc = $$$OK, list = ..Defaults()
	for i = 0:1:list.%Size() - 1 {
		set d = list.%Get(i)
		continue:..FieldKeyExists(d.object, d.field)
		set w = ..%New(), w.ObjectName = d.object, w.Field = d.field, w.Label = d.label, w.Enabled = 1
		set w.ChangedAt = $zdatetime($ztimestamp, 3), w.ChangedBy = "setup"
		set sc = $$$ADDSC(sc, w.%Save())
	}
	quit sc
}

/// Whether a field can be watched: names made of letters and digits, the class SC.Data.&lt;object&gt;
/// compiled with a uid property, and the field one of its stored properties. <var>why</var> says
/// what is wrong.
ClassMethod Valid(object As %String, field As %String, Output why As %String) As %Boolean
{
	set why = ""
	if (object '? 1A.AN) || (field '? 1A.AN) set why = "Object and field are names made of letters and digits" quit 0
	set cls = "SC.Data."_object
	if '##class(%Dictionary.CompiledClass).%ExistsId(cls) set why = "SCO has no object "_object quit 0
	if '##class(%Dictionary.CompiledProperty).%ExistsId(cls_"||uid") set why = object_" has no uid" quit 0
	set p = ##class(%Dictionary.CompiledProperty).%OpenId(cls_"||"_field)
	if '$isobject(p) set why = object_" has no field "_field quit 0
	if p.Calculated || p.Transient || (p.Collection '= "") set why = field_" is not a stored single value" quit 0
	quit 1
}

/// SQL table (schema.table, quoted) and column of a watched field, from the class dictionary.
ClassMethod SqlNames(object As %String, field As %String, Output table As %String, Output column As %String) As %Boolean
{
	set table = "", column = ""
	set c = ##class(%Dictionary.CompiledClass).%OpenId("SC.Data."_object)
	set p = ##class(%Dictionary.CompiledProperty).%OpenId("SC.Data."_object_"||"_field)
	if '$isobject(c) || '$isobject(p) quit 0
	set table = """"_c.SqlSchemaName_"""."""_c.SqlTableName_""""
	set column = """"_$select(p.SqlFieldName '= "":p.SqlFieldName, 1:field)_""""
	quit 1
}

/// Create or change a watch. Returns an error when the field cannot be watched.
ClassMethod Set(object As %String, field As %String, enabled As %Boolean = 1, label As %String = "", user As %String = "") As %Status
{
	if '..Valid(object, field, .why) quit $$$ERROR($$$GeneralError, why)
	set w = ..FieldKeyOpen(object, field)
	if '$isobject(w) set w = ..%New(), w.ObjectName = object, w.Field = field
	set w.Enabled = ''enabled
	if label '= "" set w.Label = label
	if w.Label = "" set w.Label = object_"."_field
	set w.ChangedAt = $zdatetime($ztimestamp, 3), w.ChangedBy = user
	quit w.%Save()
}

/// All watches, with whether each can be read now (custom attributes exist only once the container
/// has created them through SCO's Data Model API).
ClassMethod List() As %DynamicArray
{
	set out = []
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID, ObjectName, Field, Label, Enabled, ChangedAt, ChangedBy FROM HGuard_Audit.Watch ORDER BY ObjectName, Field")
	while rs.%Next() {
		set item = {"object":(rs.ObjectName), "field":(rs.Field), "label":(rs.Label), "changedAt":(rs.ChangedAt), "changedBy":(rs.ChangedBy)}
		do item.%Set("enabled", +rs.Enabled, "boolean")
		do item.%Set("available", ..Valid(rs.ObjectName, rs.Field), "boolean")
		do out.%Push(item)
	}
	quit out
}

/// True when this field is watched and switched on.
ClassMethod IsWatched(object As %String, field As %String) As %Boolean
{
	set w = ..FieldKeyOpen(object, field)
	quit $isobject(w) && w.Enabled
}

}
