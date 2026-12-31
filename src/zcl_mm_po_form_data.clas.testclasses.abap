*&---------------------------------------------------------------------*
*& ABAP Unit tests for ZCL_MM_PO_FORM_DATA.
*& Everything the form would print is proven here, with no
*& SmartForm, no spool and no database. Not executed in
*& this environment (no SAP system) - see README.
*&---------------------------------------------------------------------*
CLASS ltcl_po_form_data DEFINITION FINAL FOR TESTING
  DURATION SHORT
  RISK LEVEL HARMLESS.

  PRIVATE SECTION.
    DATA mo_cut TYPE REF TO zcl_mm_po_form_data.

    METHODS setup.
    METHODS valid_po_is_clean FOR TESTING.
    METHODS items_sorted_and_totalled FOR TESTING.
    METHODS price_unit_divides_amount FOR TESTING.
    METHODS line_amount_rounds_once FOR TESTING.
    METHODS deleted_item_excluded FOR TESTING.
    METHODS no_items_blocks FOR TESTING.
    METHODS duplicate_item_blocks FOR TESTING.
    METHODS zero_quantity_blocks FOR TESTING.
    METHODS zero_price_unit_blocks FOR TESTING.
    METHODS zero_price_only_warns FOR TESTING.
    METHODS missing_currency_blocks FOR TESTING.
    METHODS missing_vendor_blocks FOR TESTING.
    METHODS vendor_name_only_warns FOR TESTING.
    METHODS tax_summary_groups_bases FOR TESTING.
    METHODS total_mismatch_warns FOR TESTING.
    METHODS total_within_tolerance FOR TESTING.
    METHODS delivery_warnings FOR TESTING.

    METHODS header
      RETURNING
        VALUE(rs_header) TYPE zcl_mm_po_form_data=>ty_header.
    METHODS item
      IMPORTING
        iv_ebelp       TYPE i
      RETURNING
        VALUE(rs_item) TYPE zcl_mm_po_form_data=>ty_item_input.
    METHODS has_rule
      IMPORTING
        it_findings    TYPE zcl_mm_po_form_data=>ty_findings
        iv_rule_id     TYPE string
      RETURNING
        VALUE(rv_found) TYPE abap_bool.
ENDCLASS.


CLASS ltcl_po_form_data IMPLEMENTATION.

  METHOD setup.
    mo_cut = NEW #( ).
  ENDMETHOD.

  METHOD header.
    rs_header = VALUE #(
      ebeln          = '4500001234'
      bukrs          = '1000'
      bsart          = 'NB'
      lifnr          = '100045'
      vendor_name    = 'Acme Industrial Ltda'
      vendor_city    = 'Recife'
      vendor_country = 'BR'
      currency       = 'BRL'
      doc_date       = '20261231'
      payment_terms  = 'Z030'
      incoterms      = 'FOB Recife'
      expected_total = 0 ).
  ENDMETHOD.

  METHOD item.
    rs_item = VALUE #(
      ebelp         = iv_ebelp
      material      = 'MAT-1000'
      short_text    = 'Steel bolt M8'
      plant         = '1000'
      quantity      = 10
      unit          = 'PC'
      net_price     = '2.50'
      price_unit    = 1
      tax_code      = 'I1'
      delivery_date = '20270115'
      deleted       = abap_false ).
  ENDMETHOD.

  METHOD has_rule.
    rv_found = xsdbool(
      line_exists( it_findings[ rule_id = iv_rule_id ] ) ).
  ENDMETHOD.

  METHOD valid_po_is_clean.
    DATA(ls_result) = mo_cut->assemble(
      is_header = header( )
      it_items  = VALUE #( ( item( 10 ) ) ( item( 20 ) ) ) ).
    cl_abap_unit_assert=>assert_initial( ls_result-findings ).
    cl_abap_unit_assert=>assert_equals(
      act = ls_result-data-item_count
      exp = 2 ).
    cl_abap_unit_assert=>assert_equals(
      act = ls_result-data-total_amount
      exp = '50.00' ).
  ENDMETHOD.

  METHOD items_sorted_and_totalled.
    " Input order must not decide print order.
    DATA(ls_result) = mo_cut->assemble(
      is_header = header( )
      it_items  = VALUE #( ( item( 20 ) ) ( item( 10 ) ) ) ).
    cl_abap_unit_assert=>assert_equals(
      act = ls_result-data-items[ 1 ]-ebelp
      exp = 10 ).
    cl_abap_unit_assert=>assert_equals(
      act = ls_result-data-items[ 2 ]-ebelp
      exp = 20 ).
  ENDMETHOD.

  METHOD price_unit_divides_amount.
    " Price is per 100 units: 10 x 250.00 / 100 = 25.00.
    DATA(ls_item) = item( 10 ).
    ls_item-net_price  = '250.00'.
    ls_item-price_unit = 100.
    DATA(ls_result) = mo_cut->assemble(
      is_header = header( )
      it_items  = VALUE #( ( ls_item ) ) ).
    cl_abap_unit_assert=>assert_equals(
      act = ls_result-data-items[ 1 ]-line_amount
      exp = '25.00' ).
  ENDMETHOD.

  METHOD line_amount_rounds_once.
    DATA(ls_item) = item( 10 ).
    ls_item-quantity  = 3.
    ls_item-net_price = '3.33'.
    DATA(ls_result) = mo_cut->assemble(
      is_header = header( )
      it_items  = VALUE #( ( ls_item ) ) ).
    cl_abap_unit_assert=>assert_equals(
      act = ls_result-data-items[ 1 ]-line_amount
      exp = '9.99' ).
  ENDMETHOD.

  METHOD deleted_item_excluded.
    DATA(ls_deleted) = item( 20 ).
    ls_deleted-deleted = abap_true.
    DATA(ls_result) = mo_cut->assemble(
      is_header = header( )
      it_items  = VALUE #( ( item( 10 ) ) ( ls_deleted ) ) ).
    cl_abap_unit_assert=>assert_equals(
      act = ls_result-data-item_count
      exp = 1 ).
    cl_abap_unit_assert=>assert_equals(
      act = ls_result-data-total_amount
      exp = '25.00' ).
    cl_abap_unit_assert=>assert_true(
      has_rule( it_findings = ls_result-findings
                iv_rule_id  = 'ITEM_DELETED_EXCLUDED' ) ).
    cl_abap_unit_assert=>assert_false(
      mo_cut->has_error( ls_result-findings ) ).
  ENDMETHOD.

  METHOD no_items_blocks.
    DATA(ls_deleted) = item( 10 ).
    ls_deleted-deleted = abap_true.
    DATA(ls_result) = mo_cut->assemble(
      is_header = header( )
      it_items  = VALUE #( ( ls_deleted ) ) ).
    cl_abap_unit_assert=>assert_true(
      has_rule( it_findings = ls_result-findings
                iv_rule_id  = 'NO_ITEMS' ) ).
    cl_abap_unit_assert=>assert_true(
      mo_cut->has_error( ls_result-findings ) ).
  ENDMETHOD.

  METHOD duplicate_item_blocks.
    DATA(ls_result) = mo_cut->assemble(
      is_header = header( )
      it_items  = VALUE #( ( item( 10 ) ) ( item( 10 ) ) ) ).
    cl_abap_unit_assert=>assert_true(
      has_rule( it_findings = ls_result-findings
                iv_rule_id  = 'ITEM_DUPLICATE' ) ).
  ENDMETHOD.

  METHOD zero_quantity_blocks.
    DATA(ls_item) = item( 10 ).
    ls_item-quantity = 0.
    DATA(ls_result) = mo_cut->assemble(
      is_header = header( )
      it_items  = VALUE #( ( ls_item ) ) ).
    cl_abap_unit_assert=>assert_true(
      has_rule( it_findings = ls_result-findings
                iv_rule_id  = 'ITEM_QTY' ) ).
    cl_abap_unit_assert=>assert_true(
      mo_cut->has_error( ls_result-findings ) ).
  ENDMETHOD.

  METHOD zero_price_unit_blocks.
    DATA(ls_item) = item( 10 ).
    ls_item-price_unit = 0.
    DATA(ls_result) = mo_cut->assemble(
      is_header = header( )
      it_items  = VALUE #( ( ls_item ) ) ).
    cl_abap_unit_assert=>assert_true(
      has_rule( it_findings = ls_result-findings
                iv_rule_id  = 'ITEM_PRICE_UNIT' ) ).
    " Amount is zeroed, not dumped on division by zero.
    cl_abap_unit_assert=>assert_initial(
      ls_result-data-items[ 1 ]-line_amount ).
  ENDMETHOD.

  METHOD zero_price_only_warns.
    DATA(ls_item) = item( 10 ).
    ls_item-net_price = 0.
    DATA(ls_result) = mo_cut->assemble(
      is_header = header( )
      it_items  = VALUE #( ( ls_item ) ) ).
    cl_abap_unit_assert=>assert_true(
      has_rule( it_findings = ls_result-findings
                iv_rule_id  = 'ITEM_PRICE_ZERO' ) ).
    cl_abap_unit_assert=>assert_false(
      mo_cut->has_error( ls_result-findings ) ).
  ENDMETHOD.

  METHOD missing_currency_blocks.
    DATA(ls_header) = header( ).
    ls_header-currency = ''.
    DATA(ls_result) = mo_cut->assemble(
      is_header = ls_header
      it_items  = VALUE #( ( item( 10 ) ) ) ).
    cl_abap_unit_assert=>assert_true(
      has_rule( it_findings = ls_result-findings
                iv_rule_id  = 'CURRENCY_INVALID' ) ).
  ENDMETHOD.

  METHOD missing_vendor_blocks.
    DATA(ls_header) = header( ).
    ls_header-lifnr = ''.
    DATA(ls_result) = mo_cut->assemble(
      is_header = ls_header
      it_items  = VALUE #( ( item( 10 ) ) ) ).
    cl_abap_unit_assert=>assert_true(
      has_rule( it_findings = ls_result-findings
                iv_rule_id  = 'VENDOR_EMPTY' ) ).
  ENDMETHOD.

  METHOD vendor_name_only_warns.
    DATA(ls_header) = header( ).
    ls_header-vendor_name = ''.
    DATA(ls_result) = mo_cut->assemble(
      is_header = ls_header
      it_items  = VALUE #( ( item( 10 ) ) ) ).
    cl_abap_unit_assert=>assert_true(
      has_rule( it_findings = ls_result-findings
                iv_rule_id  = 'VENDOR_NAME_EMPTY' ) ).
    cl_abap_unit_assert=>assert_false(
      mo_cut->has_error( ls_result-findings ) ).
  ENDMETHOD.

  METHOD tax_summary_groups_bases.
    DATA(ls_second) = item( 20 ).
    ls_second-tax_code = 'I2'.
    DATA(ls_third) = item( 30 ).
    DATA(ls_result) = mo_cut->assemble(
      is_header = header( )
      it_items  = VALUE #( ( item( 10 ) )
                           ( ls_second )
                           ( ls_third ) ) ).
    cl_abap_unit_assert=>assert_equals(
      act = lines( ls_result-data-tax_summary )
      exp = 2 ).
    DATA(ls_i1) = ls_result-data-tax_summary[ tax_code = 'I1' ].
    cl_abap_unit_assert=>assert_equals(
      act = ls_i1-item_count
      exp = 2 ).
    cl_abap_unit_assert=>assert_equals(
      act = ls_i1-base_amount
      exp = '50.00' ).
  ENDMETHOD.

  METHOD total_mismatch_warns.
    DATA(ls_header) = header( ).
    ls_header-expected_total = '999.00'.
    DATA(ls_result) = mo_cut->assemble(
      is_header = ls_header
      it_items  = VALUE #( ( item( 10 ) ) ) ).
    cl_abap_unit_assert=>assert_true(
      has_rule( it_findings = ls_result-findings
                iv_rule_id  = 'TOTAL_MISMATCH' ) ).
    cl_abap_unit_assert=>assert_false(
      mo_cut->has_error( ls_result-findings ) ).
  ENDMETHOD.

  METHOD total_within_tolerance.
    " One cent of stored rounding on one line is noise,
    " not a mismatch.
    DATA(ls_header) = header( ).
    ls_header-expected_total = '25.01'.
    DATA(ls_result) = mo_cut->assemble(
      is_header = ls_header
      it_items  = VALUE #( ( item( 10 ) ) ) ).
    cl_abap_unit_assert=>assert_false(
      has_rule( it_findings = ls_result-findings
                iv_rule_id  = 'TOTAL_MISMATCH' ) ).
  ENDMETHOD.

  METHOD delivery_warnings.
    DATA(ls_missing) = item( 10 ).
    CLEAR ls_missing-delivery_date.
    DATA(ls_past) = item( 20 ).
    ls_past-delivery_date = '20260101'.
    DATA(ls_result) = mo_cut->assemble(
      is_header = header( )
      it_items  = VALUE #( ( ls_missing ) ( ls_past ) ) ).
    cl_abap_unit_assert=>assert_true(
      has_rule( it_findings = ls_result-findings
                iv_rule_id  = 'ITEM_DELIVERY_MISSING' ) ).
    cl_abap_unit_assert=>assert_true(
      has_rule( it_findings = ls_result-findings
                iv_rule_id  = 'ITEM_DELIVERY_PAST' ) ).
    cl_abap_unit_assert=>assert_false(
      mo_cut->has_error( ls_result-findings ) ).
  ENDMETHOD.

ENDCLASS.
