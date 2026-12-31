*&---------------------------------------------------------------------*
*& Class ZCL_MM_PO_FORM_DATA
*&---------------------------------------------------------------------*
*& Assembles everything a purchase-order print form needs, and
*& nothing the form layout should compute by itself.
*&
*& A SmartForm (or an Adobe form) is a layout with a data
*& interface: import parameters, tables and global definitions.
*& The classic failure mode is business logic smeared into the
*& form - totals in a text element, conditions hiding rows,
*& rounding decided by a field format. Nobody can unit-test a
*& window. So this class is the contract: it receives the raw
*& document snapshot, validates it, sorts the items, computes
*& every line amount, the tax-code summary and the document
*& total, and hands the form a finished structure. The layout
*& only places values on the page.
*&
*& Severity is a deliberate split. The purchase order already
*& exists; printing is not the moment to re-litigate whether
*& it should have been saved. Structural problems that would
*& produce a wrong or unreadable document are errors and stop
*& the print (no items, duplicate item number, quantity or
*& price unit that makes the amount meaningless). Business
*& oddities that the buyer may have intended are warnings:
*& they are reported, and the form still prints what is saved.
*&---------------------------------------------------------------------*
CLASS zcl_mm_po_form_data DEFINITION
  PUBLIC
  FINAL
  CREATE PUBLIC.

  PUBLIC SECTION.
    CONSTANTS co_severity_error   TYPE c LENGTH 1 VALUE 'E'.
    CONSTANTS co_severity_warning TYPE c LENGTH 1 VALUE 'W'.

    " Header exactly as the form interface imports it.
    " expected_total is the cross-check value (sum of
    " EKPO-NETWR in the reader); zero means "not supplied".
    TYPES: BEGIN OF ty_header,
             ebeln          TYPE string,
             bukrs          TYPE string,
             bsart          TYPE string,
             lifnr          TYPE string,
             vendor_name    TYPE string,
             vendor_city    TYPE string,
             vendor_country TYPE string,
             currency       TYPE string,
             doc_date       TYPE d,
             payment_terms  TYPE string,
             incoterms      TYPE string,
             expected_total TYPE p LENGTH 10 DECIMALS 2,
           END OF ty_header.

    TYPES: BEGIN OF ty_item_input,
             ebelp         TYPE i,
             material      TYPE string,
             short_text    TYPE string,
             plant         TYPE string,
             quantity      TYPE p LENGTH 8 DECIMALS 3,
             unit          TYPE string,
             net_price     TYPE p LENGTH 8 DECIMALS 2,
             price_unit    TYPE i,
             tax_code      TYPE string,
             delivery_date TYPE d,
             deleted       TYPE abap_bool,
           END OF ty_item_input.
    TYPES ty_item_inputs TYPE STANDARD TABLE OF ty_item_input
      WITH EMPTY KEY.

    " Item as printed: input plus the computed line amount.
    " The form never multiplies quantity by price.
    TYPES: BEGIN OF ty_form_item,
             ebelp         TYPE i,
             material      TYPE string,
             short_text    TYPE string,
             plant         TYPE string,
             quantity      TYPE p LENGTH 8 DECIMALS 3,
             unit          TYPE string,
             net_price     TYPE p LENGTH 8 DECIMALS 2,
             price_unit    TYPE i,
             tax_code      TYPE string,
             delivery_date TYPE d,
             line_amount   TYPE p LENGTH 10 DECIMALS 2,
           END OF ty_form_item.
    TYPES ty_form_items TYPE STANDARD TABLE OF ty_form_item
      WITH EMPTY KEY.

    " Base amount per tax code, for the totals window.
    " This is a base summary, not a tax calculation: the
    " rate lives in the tax procedure, not in the form.
    TYPES: BEGIN OF ty_tax_summary,
             tax_code    TYPE string,
             item_count  TYPE i,
             base_amount TYPE p LENGTH 10 DECIMALS 2,
           END OF ty_tax_summary.
    TYPES ty_tax_summaries TYPE STANDARD TABLE OF ty_tax_summary
      WITH EMPTY KEY.

    TYPES: BEGIN OF ty_form_data,
             header       TYPE ty_header,
             items        TYPE ty_form_items,
             tax_summary  TYPE ty_tax_summaries,
             total_amount TYPE p LENGTH 10 DECIMALS 2,
             item_count   TYPE i,
           END OF ty_form_data.

    TYPES: BEGIN OF ty_finding,
             severity TYPE c LENGTH 1,
             rule_id  TYPE string,
             ebelp    TYPE i,
             message  TYPE string,
           END OF ty_finding.
    TYPES ty_findings TYPE STANDARD TABLE OF ty_finding
      WITH EMPTY KEY.

    TYPES: BEGIN OF ty_result,
             data     TYPE ty_form_data,
             findings TYPE ty_findings,
           END OF ty_result.

    METHODS assemble
      IMPORTING
        is_header       TYPE ty_header
        it_items        TYPE ty_item_inputs
      RETURNING
        VALUE(rs_result) TYPE ty_result.

    METHODS has_error
      IMPORTING
        it_findings     TYPE ty_findings
      RETURNING
        VALUE(rv_error) TYPE abap_bool.

  PRIVATE SECTION.
    METHODS add_finding
      IMPORTING
        iv_severity TYPE c
        iv_rule_id  TYPE string
        iv_ebelp    TYPE i
        iv_message  TYPE string
      CHANGING
        ct_findings TYPE ty_findings.
ENDCLASS.


CLASS zcl_mm_po_form_data IMPLEMENTATION.

  METHOD assemble.
    rs_result-data-header = is_header.

    " ---- Header: what makes the document identifiable ----
    IF condense( is_header-ebeln ) IS INITIAL.
      add_finding(
        EXPORTING iv_severity = co_severity_error
                  iv_rule_id  = 'EBELN_EMPTY'
                  iv_ebelp    = 0
                  iv_message  = 'Purchase order number is required'
        CHANGING ct_findings = rs_result-findings ).
    ENDIF.

    IF condense( is_header-lifnr ) IS INITIAL.
      add_finding(
        EXPORTING iv_severity = co_severity_error
                  iv_rule_id  = 'VENDOR_EMPTY'
                  iv_ebelp    = 0
                  iv_message  = 'Vendor is required on a PO form'
        CHANGING ct_findings = rs_result-findings ).
    ELSEIF condense( is_header-vendor_name ) IS INITIAL.
      " The PO exists and the vendor exists; the address
      " window would print blank. Warn, do not block: the
      " fix is vendor master data, not this print run.
      add_finding(
        EXPORTING iv_severity = co_severity_warning
                  iv_rule_id  = 'VENDOR_NAME_EMPTY'
                  iv_ebelp    = 0
                  iv_message  = 'Vendor name is empty (LFA1-NAME1)'
        CHANGING ct_findings = rs_result-findings ).
    ENDIF.

    " Amounts without a currency are not amounts. EKPO
    " carries no currency of its own; EKKO-WAERS governs
    " every line, which is why it is checked once here.
    IF strlen( condense( is_header-currency ) ) <> 3.
      add_finding(
        EXPORTING iv_severity = co_severity_error
                  iv_rule_id  = 'CURRENCY_INVALID'
                  iv_ebelp    = 0
                  iv_message  = 'Currency must be a 3-char ISO code'
        CHANGING ct_findings = rs_result-findings ).
    ENDIF.

    " ---- Items: exclude deleted, validate, compute ----
    DATA lt_active TYPE ty_item_inputs.
    LOOP AT it_items INTO DATA(ls_input).
      IF ls_input-deleted = abap_true.
        " EKPO-LOEKZ: a deleted item must not reach the
        " vendor. Excluding it silently would hide why the
        " printed total differs from a naive EKPO sum, so
        " the exclusion itself is reported.
        add_finding(
          EXPORTING iv_severity = co_severity_warning
                    iv_rule_id  = 'ITEM_DELETED_EXCLUDED'
                    iv_ebelp    = ls_input-ebelp
                    iv_message  = 'Deleted item excluded from form'
          CHANGING ct_findings = rs_result-findings ).
      ELSE.
        APPEND ls_input TO lt_active.
      ENDIF.
    ENDLOOP.

    IF lt_active IS INITIAL.
      add_finding(
        EXPORTING iv_severity = co_severity_error
                  iv_rule_id  = 'NO_ITEMS'
                  iv_ebelp    = 0
                  iv_message  = 'No printable items on this PO'
        CHANGING ct_findings = rs_result-findings ).
    ENDIF.

    SORT lt_active BY ebelp.

    DATA lv_previous_ebelp TYPE i.
    LOOP AT lt_active INTO ls_input.
      IF ls_input-ebelp = lv_previous_ebelp.
        add_finding(
          EXPORTING iv_severity = co_severity_error
                    iv_rule_id  = 'ITEM_DUPLICATE'
                    iv_ebelp    = ls_input-ebelp
                    iv_message  = 'Item number appears twice'
          CHANGING ct_findings = rs_result-findings ).
      ENDIF.
      lv_previous_ebelp = ls_input-ebelp.

      IF ls_input-quantity <= 0.
        add_finding(
          EXPORTING iv_severity = co_severity_error
                    iv_rule_id  = 'ITEM_QTY'
                    iv_ebelp    = ls_input-ebelp
                    iv_message  = 'Quantity must be positive'
          CHANGING ct_findings = rs_result-findings ).
      ENDIF.

      " NETPR is the price per PEINH units. A zero price
      " unit makes the line amount undefined, not zero.
      IF ls_input-price_unit <= 0.
        add_finding(
          EXPORTING iv_severity = co_severity_error
                    iv_rule_id  = 'ITEM_PRICE_UNIT'
                    iv_ebelp    = ls_input-ebelp
                    iv_message  = 'Price unit (PEINH) must be > 0'
          CHANGING ct_findings = rs_result-findings ).
      ENDIF.

      IF ls_input-net_price < 0.
        add_finding(
          EXPORTING iv_severity = co_severity_error
                    iv_rule_id  = 'ITEM_PRICE_NEGATIVE'
                    iv_ebelp    = ls_input-ebelp
                    iv_message  = 'Net price cannot be negative'
          CHANGING ct_findings = rs_result-findings ).
      ELSEIF ls_input-net_price = 0.
        " Free-of-charge items exist; printing one is
        " legitimate, forgetting to price one is not.
        " The form cannot tell the difference - warning.
        add_finding(
          EXPORTING iv_severity = co_severity_warning
                    iv_rule_id  = 'ITEM_PRICE_ZERO'
                    iv_ebelp    = ls_input-ebelp
                    iv_message  = 'Item priced at zero'
          CHANGING ct_findings = rs_result-findings ).
      ENDIF.

      IF condense( ls_input-unit ) IS INITIAL.
        add_finding(
          EXPORTING iv_severity = co_severity_error
                    iv_rule_id  = 'ITEM_UNIT_EMPTY'
                    iv_ebelp    = ls_input-ebelp
                    iv_message  = 'Order unit is required'
          CHANGING ct_findings = rs_result-findings ).
      ENDIF.

      IF condense( ls_input-short_text ) IS INITIAL.
        add_finding(
          EXPORTING iv_severity = co_severity_warning
                    iv_rule_id  = 'ITEM_TEXT_EMPTY'
                    iv_ebelp    = ls_input-ebelp
                    iv_message  = 'Short text is empty (TXZ01)'
          CHANGING ct_findings = rs_result-findings ).
      ENDIF.

      IF ls_input-delivery_date IS INITIAL.
        add_finding(
          EXPORTING iv_severity = co_severity_warning
                    iv_rule_id  = 'ITEM_DELIVERY_MISSING'
                    iv_ebelp    = ls_input-ebelp
                    iv_message  = 'No delivery date (EKET-EINDT)'
          CHANGING ct_findings = rs_result-findings ).
      ELSEIF is_header-doc_date IS NOT INITIAL
        AND ls_input-delivery_date < is_header-doc_date.
        add_finding(
          EXPORTING iv_severity = co_severity_warning
                    iv_rule_id  = 'ITEM_DELIVERY_PAST'
                    iv_ebelp    = ls_input-ebelp
                    iv_message  = 'Delivery before document date'
          CHANGING ct_findings = rs_result-findings ).
      ENDIF.

      IF condense( ls_input-tax_code ) IS INITIAL.
        add_finding(
          EXPORTING iv_severity = co_severity_warning
                    iv_rule_id  = 'ITEM_TAX_CODE_EMPTY'
                    iv_ebelp    = ls_input-ebelp
                    iv_message  = 'Tax code empty (EKPO-MWSKZ)'
          CHANGING ct_findings = rs_result-findings ).
      ENDIF.

      " Line amount, rounded once, here - never by a
      " field format in the layout. Guarded so an invalid
      " price unit reports its finding instead of dumping.
      DATA lv_amount TYPE p LENGTH 10 DECIMALS 2.
      IF ls_input-price_unit > 0 AND ls_input-quantity > 0.
        lv_amount = round(
          val = ls_input-quantity * ls_input-net_price
                / ls_input-price_unit
          dec = 2 ).
      ELSE.
        lv_amount = 0.
      ENDIF.

      APPEND VALUE #(
        ebelp         = ls_input-ebelp
        material      = ls_input-material
        short_text    = ls_input-short_text
        plant         = ls_input-plant
        quantity      = ls_input-quantity
        unit          = ls_input-unit
        net_price     = ls_input-net_price
        price_unit    = ls_input-price_unit
        tax_code      = ls_input-tax_code
        delivery_date = ls_input-delivery_date
        line_amount   = lv_amount )
        TO rs_result-data-items.

      rs_result-data-total_amount =
        rs_result-data-total_amount + lv_amount.

      " Tax-code base summary, accumulated in memory.
      READ TABLE rs_result-data-tax_summary
        INTO DATA(ls_tax)
        WITH KEY tax_code = ls_input-tax_code.
      IF sy-subrc = 0.
        ls_tax-item_count  = ls_tax-item_count + 1.
        ls_tax-base_amount = ls_tax-base_amount + lv_amount.
        MODIFY rs_result-data-tax_summary FROM ls_tax
          TRANSPORTING item_count base_amount
          WHERE tax_code = ls_input-tax_code.
      ELSE.
        APPEND VALUE #( tax_code    = ls_input-tax_code
                        item_count  = 1
                        base_amount = lv_amount )
          TO rs_result-data-tax_summary.
      ENDIF.
    ENDLOOP.

    SORT rs_result-data-tax_summary BY tax_code.
    rs_result-data-item_count = lines( rs_result-data-items ).

    " Cross-check against the stored document value. Each
    " EKPO-NETWR is itself rounded, so the tolerance grows
    " with the item count: one cent per line. Beyond that,
    " somebody's arithmetic disagrees and the printed total
    " must not silently win.
    IF is_header-expected_total > 0
      AND rs_result-data-item_count > 0.
      DATA(lv_diff) = abs( rs_result-data-total_amount
                           - is_header-expected_total ).
      DATA(lv_tolerance) =
        CONV p( rs_result-data-item_count ) / 100.
      IF lv_diff > lv_tolerance.
        add_finding(
          EXPORTING iv_severity = co_severity_warning
                    iv_rule_id  = 'TOTAL_MISMATCH'
                    iv_ebelp    = 0
                    iv_message  =
                      |Computed total differs from stored | &&
                      |value by { lv_diff }|
          CHANGING ct_findings = rs_result-findings ).
      ENDIF.
    ENDIF.
  ENDMETHOD.

  METHOD has_error.
    rv_error = xsdbool(
      line_exists( it_findings[ severity = co_severity_error ] ) ).
  ENDMETHOD.

  METHOD add_finding.
    APPEND VALUE #( severity = iv_severity
                    rule_id  = iv_rule_id
                    ebelp    = iv_ebelp
                    message  = iv_message )
      TO ct_findings.
  ENDMETHOD.

ENDCLASS.
