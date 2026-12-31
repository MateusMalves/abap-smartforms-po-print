*&---------------------------------------------------------------------*
*& Class ZCL_MM_PO_FORM_READER
*&---------------------------------------------------------------------*
*& Reads one purchase order into the snapshot that
*& ZCL_MM_PO_FORM_DATA assembles. This is the only class in
*& the project that touches the database, and it contains no
*& form logic: three set-based SELECTs, then mapping.
*&
*&  - EKKO joined to LFA1 for the vendor address window.
*&  - EKPO for the items, including LOEKZ and NETWR. The
*&    deleted flag is passed through, not filtered here:
*&    excluding deleted items is a form rule, and form rules
*&    live in the assembler where they are tested. NETWR is
*&    summed into expected_total as the cross-check value.
*&  - EKET for delivery dates. Joining EKET into the item
*&    SELECT would duplicate items with several schedule
*&    lines, so schedule lines are read separately and the
*&    earliest date per item is mapped in memory.
*&
*& In a real output-determination setup (NAST / message
*& control) the driver program receives the document number
*& from the message record instead of a selection screen;
*& the reader does not care who asked.
*&---------------------------------------------------------------------*
CLASS zcl_mm_po_form_reader DEFINITION
  PUBLIC
  FINAL
  CREATE PUBLIC.

  PUBLIC SECTION.
    TYPES: BEGIN OF ty_snapshot,
             found  TYPE abap_bool,
             header TYPE zcl_mm_po_form_data=>ty_header,
             items  TYPE zcl_mm_po_form_data=>ty_item_inputs,
           END OF ty_snapshot.

    METHODS read
      IMPORTING
        iv_ebeln          TYPE string
      RETURNING
        VALUE(rs_snapshot) TYPE ty_snapshot.
ENDCLASS.


CLASS zcl_mm_po_form_reader IMPLEMENTATION.

  METHOD read.
    DATA(lv_ebeln) = condense( iv_ebeln ).

    SELECT SINGLE ekko~ebeln, ekko~bukrs, ekko~bsart,
                  ekko~lifnr, ekko~waers, ekko~bedat,
                  ekko~zterm, ekko~inco1, ekko~inco2,
                  lfa1~name1, lfa1~ort01, lfa1~land1
      FROM ekko
      INNER JOIN lfa1
        ON lfa1~lifnr = ekko~lifnr
      WHERE ekko~ebeln = @lv_ebeln
      INTO @DATA(ls_header).
    IF sy-subrc <> 0.
      " Not found is an answer, not an exception: the
      " caller reports it and nothing is printed.
      RETURN.
    ENDIF.
    rs_snapshot-found = abap_true.

    rs_snapshot-header = VALUE #(
      ebeln          = ls_header-ebeln
      bukrs          = ls_header-bukrs
      bsart          = ls_header-bsart
      lifnr          = ls_header-lifnr
      vendor_name    = ls_header-name1
      vendor_city    = ls_header-ort01
      vendor_country = ls_header-land1
      currency       = ls_header-waers
      doc_date       = ls_header-bedat
      payment_terms  = ls_header-zterm
      incoterms      = |{ ls_header-inco1 } { ls_header-inco2 }| ).

    SELECT ebelp, matnr, txz01, werks, menge, meins,
           netpr, peinh, mwskz, loekz, netwr
      FROM ekpo
      WHERE ebeln = @lv_ebeln
      ORDER BY ebelp
      INTO TABLE @DATA(lt_items).

    SELECT ebelp, eindt
      FROM eket
      WHERE ebeln = @lv_ebeln
      ORDER BY ebelp, etenr
      INTO TABLE @DATA(lt_schedule).

    " Earliest schedule line per item: the table is sorted
    " by item and schedule line, so the first row seen for
    " an item wins and later rows are ignored.
    TYPES: BEGIN OF ty_delivery,
             ebelp TYPE i,
             eindt TYPE d,
           END OF ty_delivery.
    DATA lt_earliest TYPE HASHED TABLE OF ty_delivery
      WITH UNIQUE KEY ebelp.
    LOOP AT lt_schedule INTO DATA(ls_schedule).
      DATA(lv_ebelp) = CONV i( ls_schedule-ebelp ).
      IF NOT line_exists( lt_earliest[ ebelp = lv_ebelp ] ).
        INSERT VALUE #( ebelp = lv_ebelp
                         eindt = ls_schedule-eindt )
          INTO TABLE lt_earliest.
      ENDIF.
    ENDLOOP.

    LOOP AT lt_items INTO DATA(ls_item).
      DATA(lv_item_no) = CONV i( ls_item-ebelp ).
      DATA lv_delivery TYPE d.
      READ TABLE lt_earliest INTO DATA(ls_earliest)
        WITH TABLE KEY ebelp = lv_item_no.
      IF sy-subrc = 0.
        lv_delivery = ls_earliest-eindt.
      ELSE.
        CLEAR lv_delivery.
      ENDIF.

      APPEND VALUE #(
        ebelp         = lv_item_no
        material      = ls_item-matnr
        short_text    = ls_item-txz01
        plant         = ls_item-werks
        quantity      = ls_item-menge
        unit          = ls_item-meins
        net_price     = ls_item-netpr
        price_unit    = ls_item-peinh
        tax_code      = ls_item-mwskz
        delivery_date = lv_delivery
        deleted       = xsdbool( ls_item-loekz IS NOT INITIAL ) )
        TO rs_snapshot-items.

      " Stored value of printable items only, so the
      " assembler's cross-check compares like with like.
      IF ls_item-loekz IS INITIAL.
        rs_snapshot-header-expected_total =
          rs_snapshot-header-expected_total + ls_item-netwr.
      ENDIF.
    ENDLOOP.
  ENDMETHOD.

ENDCLASS.
