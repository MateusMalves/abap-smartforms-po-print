*&---------------------------------------------------------------------*
*& Report ZMM_PO_PRINT_FORM
*&---------------------------------------------------------------------*
*& Print driver for one purchase order: read -> assemble ->
*& report findings -> print/preview. Preview is the default;
*& sending paper or spool is the explicit choice.
*&
*& In a productive MM setup this report is not how POs get
*& printed: output determination (message control, NAST,
*& condition records, ME9F) triggers a driver program when
*& the PO is saved/released, with printer and copies from
*& customizing. This program is the same driver shape with
*& a selection screen in front of it, so the form can be
*& exercised on demand - which is also how forms are
*& developed and debugged in practice.
*&---------------------------------------------------------------------*
REPORT zmm_po_print_form.

PARAMETERS p_ebeln TYPE ekko-ebeln OBLIGATORY.
PARAMETERS p_form  TYPE c LENGTH 30
  DEFAULT 'ZMM_PO_FORM'.
PARAMETERS p_prev  AS CHECKBOX DEFAULT 'X'.
PARAMETERS p_dest  TYPE c LENGTH 4.
PARAMETERS p_copy  TYPE i DEFAULT 1.
PARAMETERS p_lang  TYPE spras.

INITIALIZATION.
  p_lang = sy-langu.

AT SELECTION-SCREEN.
  IF p_copy < 1 OR p_copy > 99.
    MESSAGE 'Copies must be between 1 and 99' TYPE 'E'.
  ENDIF.
  IF p_prev IS INITIAL AND p_dest IS INITIAL.
    MESSAGE 'Output destination is required to print'
      TYPE 'E'.
  ENDIF.
  IF p_form IS INITIAL.
    MESSAGE 'Form name is required' TYPE 'E'.
  ENDIF.

START-OF-SELECTION.
  DATA(ls_snapshot) = NEW zcl_mm_po_form_reader( )->read(
    CONV string( p_ebeln ) ).

  IF ls_snapshot-found = abap_false.
    WRITE: / |Purchase order { p_ebeln } not found|.
    RETURN.
  ENDIF.

  DATA(lo_data) = NEW zcl_mm_po_form_data( ).
  DATA(ls_result) = lo_data->assemble(
    is_header = ls_snapshot-header
    it_items  = ls_snapshot-items ).

  " Findings first, always: a warning nobody saw is a
  " defect that reached the vendor.
  LOOP AT ls_result-findings INTO DATA(ls_finding).
    WRITE: / ls_finding-severity,
             ls_finding-rule_id,
             ls_finding-ebelp,
             ls_finding-message.
  ENDLOOP.

  IF lo_data->has_error( ls_result-findings ) = abap_true.
    WRITE: / 'Print aborted: structural errors above.'.
    RETURN.
  ENDIF.

  WRITE: / |PO { ls_result-data-header-ebeln }| &&
           | vendor { ls_result-data-header-vendor_name }| &&
           | items { ls_result-data-item_count }| &&
           | total { ls_result-data-total_amount }| &&
           | { ls_result-data-header-currency }|.

  DATA(ls_print) = NEW zcl_mm_po_smartform_printer( )->print(
    is_data    = ls_result-data
    is_options = VALUE #(
      form_name   = CONV string( p_form )
      language    = p_lang
      preview     = xsdbool( p_prev = 'X' )
      destination = CONV string( p_dest )
      copies      = p_copy
      spool_title = |PO { ls_result-data-header-ebeln }| ) ).

  WRITE: / ls_print-message.
  IF ls_print-function_module IS NOT INITIAL.
    WRITE: / |Generated function module: | &&
             |{ ls_print-function_module }|.
  ENDIF.
