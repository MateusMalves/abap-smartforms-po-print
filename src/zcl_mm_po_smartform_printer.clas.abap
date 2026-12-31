*&---------------------------------------------------------------------*
*& Class ZCL_MM_PO_SMARTFORM_PRINTER
*&---------------------------------------------------------------------*
*& Drives the SmartForm. A SmartForm is not called by name:
*& activating it in SMARTFORMS generates a function module
*& (the /1BCDWB/SF... name), and that generated name is an
*& implementation detail that changes across systems and
*& regenerations. Hardcoding it is the classic beginner
*& mistake. The supported route is the one used here:
*&
*&   1. SSF_FUNCTION_MODULE_NAME resolves form -> generated
*&      function module, at runtime, in this system.
*&   2. The generated module is called dynamically with the
*&      control structure (SSFCTRLOP: preview, dialog,
*&      language, device), the output options (SSFCOMPOP:
*&      destination, copies, spool title) and the form
*&      interface parameters.
*&   3. Every exception is mapped to a result the caller
*&      can report. A print run that fails silently, or
*&      dumps, is worse than one that refuses.
*&
*& The interface parameters below - IS_HEADER, IT_ITEMS,
*& IT_TAX_SUMMARY, IV_TOTAL_AMOUNT - are the contract with
*& the form definition (README documents the form side).
*& Renaming one here without renaming it in SMARTFORMS
*& breaks the call, exactly like renaming a field in a
*& Python dataclass breaks its template.
*&
*& Adobe Forms would replace only this class: SFP interface
*& + layout, FP_FUNCTION_MODULE_NAME, FP_JOB_OPEN/CLOSE
*& around the call, PDF out. The assembler and the reader
*& would not change - that separation is the design.
*&---------------------------------------------------------------------*
CLASS zcl_mm_po_smartform_printer DEFINITION
  PUBLIC
  FINAL
  CREATE PUBLIC.

  PUBLIC SECTION.
    CONSTANTS co_default_form TYPE string VALUE 'ZMM_PO_FORM'.
    CONSTANTS co_max_copies   TYPE i VALUE 99.

    TYPES: BEGIN OF ty_options,
             form_name   TYPE string,
             language    TYPE c LENGTH 1,
             preview     TYPE abap_bool,
             destination TYPE string,
             copies      TYPE i,
             spool_title TYPE string,
           END OF ty_options.

    TYPES: BEGIN OF ty_result,
             success         TYPE abap_bool,
             function_module TYPE string,
             message         TYPE string,
           END OF ty_result.

    METHODS print
      IMPORTING
        is_data          TYPE zcl_mm_po_form_data=>ty_form_data
        is_options       TYPE ty_options
      RETURNING
        VALUE(rs_result) TYPE ty_result.

  PRIVATE SECTION.
    METHODS validate_options
      IMPORTING
        is_options       TYPE ty_options
      RETURNING
        VALUE(rv_error)  TYPE string.
ENDCLASS.


CLASS zcl_mm_po_smartform_printer IMPLEMENTATION.

  METHOD print.
    DATA(lv_error) = validate_options( is_options ).
    IF lv_error IS NOT INITIAL.
      rs_result-message = lv_error.
      RETURN.
    ENDIF.

    DATA(lv_form) = to_upper( condense( is_options-form_name ) ).

    " Resolve the generated function module. Never call a
    " /1BCDWB/SF... name directly.
    DATA lv_fm TYPE rs38l_fnam.
    CALL FUNCTION 'SSF_FUNCTION_MODULE_NAME'
      EXPORTING
        formname           = lv_form
      IMPORTING
        fm_name            = lv_fm
      EXCEPTIONS
        no_form            = 1
        no_function_module = 2
        OTHERS             = 3.
    IF sy-subrc <> 0.
      rs_result-message =
        |SmartForm { lv_form } not found or not active | &&
        |(SSF_FUNCTION_MODULE_NAME, sy-subrc { sy-subrc })|.
      RETURN.
    ENDIF.
    rs_result-function_module = lv_fm.

    DATA ls_control TYPE ssfctrlop.
    ls_control-preview   = is_options-preview.
    " No print dialog: destination and copies are decided
    " by the caller (selection screen today, message
    " control in a real output setup), not re-asked here.
    ls_control-no_dialog = abap_true.
    ls_control-langu     = is_options-language.
    ls_control-device    = 'PRINTER'.

    DATA ls_output TYPE ssfcompop.
    ls_output-tddest   = is_options-destination.
    ls_output-tdcopies = is_options-copies.
    ls_output-tdtitle  = is_options-spool_title.
    " New spool request per document, deleted after print
    " only when actually printing - a preview must not
    " consume anything.
    ls_output-tdnewid  = abap_true.
    ls_output-tddelete = xsdbool( is_options-preview = abap_false ).

    " user_settings = space: spool defaults from the user
    " master (SU01) must not override what the caller
    " explicitly chose.
    CALL FUNCTION lv_fm
      EXPORTING
        control_parameters = ls_control
        output_options     = ls_output
        user_settings      = abap_false
        is_header          = is_data-header
        it_items           = is_data-items
        it_tax_summary     = is_data-tax_summary
        iv_total_amount    = is_data-total_amount
      EXCEPTIONS
        formatting_error   = 1
        internal_error     = 2
        send_error         = 3
        user_canceled      = 4
        OTHERS             = 5.

    CASE sy-subrc.
      WHEN 0.
        rs_result-success = abap_true.
        IF is_options-preview = abap_true.
          rs_result-message = 'Preview generated'.
        ELSE.
          rs_result-message =
            |Sent to spool destination { is_options-destination }|.
        ENDIF.
      WHEN 1.
        rs_result-message =
          'Formatting error inside the form layout'.
      WHEN 2.
        rs_result-message = 'Internal error in form processing'.
      WHEN 3.
        rs_result-message = 'Send/output error (spool or device)'.
      WHEN 4.
        rs_result-message = 'Canceled by user'.
      WHEN OTHERS.
        rs_result-message =
          |Form call failed, sy-subrc { sy-subrc }|.
    ENDCASE.
  ENDMETHOD.

  METHOD validate_options.
    IF condense( is_options-form_name ) IS INITIAL.
      rv_error = 'Form name is required'.
      RETURN.
    ENDIF.
    IF is_options-copies < 1 OR is_options-copies > co_max_copies.
      rv_error = |Copies must be between 1 and { co_max_copies }|.
      RETURN.
    ENDIF.
    IF is_options-preview = abap_false
      AND condense( is_options-destination ) IS INITIAL.
      rv_error =
        'Output destination is required when not previewing'.
      RETURN.
    ENDIF.
    IF is_options-language IS INITIAL.
      rv_error = 'Form language is required'.
      RETURN.
    ENDIF.
  ENDMETHOD.

ENDCLASS.
