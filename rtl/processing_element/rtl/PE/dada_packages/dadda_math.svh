// =============================================================================
// dadda_math.svh : builds the Dadda schedule at elaboration time.
//
// Include file, pasted inside dadda_tree (and tb_dadda_tree) after
// pe_const.svh and dadda_types.svh, so the functions can follow that module's
// parameters. Uses from the including module: ACC_W, NROWS, NUM_LAYERS_D,
// PE_CONST and the types of dadda_types.svh.
//
// VHDL -> SystemVerilog notes:
//   * VHDL splits a package into declaration + body. Here the function
//     bodies are written in place.
//   * "function automatic": every call gets its own copy of the local
//     variables, like a VHDL function. Needed for constant functions that call
//     each other.
//   * VHDL "variable x : integer := 0;" -> SV "int x = 0;". All declarations
//     have to sit at the top of the function, before the first statement.
//   * VHDL "(others => (others => '0'))" -> SV "'0" for the packed
//     multi-level types (see dadda_types.svh), "'{default: 0}" for the 1-D
//     unpacked int arrays.
//   * VHDL "for i in a to b loop"      -> SV "for (int i = a; i <= b; i++)"
//     VHDL "for i in b downto a loop"  -> SV "for (int i = b; i >= a; i--)"
//   * VHDL "assert ... severity failure" -> SV "$fatal". It is written as an
//     "if" around $fatal instead of an "assert" statement, because these
//     functions run at elaboration time (constant functions) and an
//     immediate assertion is not allowed there.
// =============================================================================
  typedef sys_t [0:2] full_sys_t;   // packed, see dadda_types.svh


  function automatic int num_rows_dadda(int level);
    int height = 0;
    if (level == (NUM_LAYERS_D-1)) begin
      height = NROWS;
    end else begin
      height = height_dadda(level);
    end
    return height;
  endfunction : num_rows_dadda



  function automatic row_t making_inital_layer(int IN_W, int NUM_MUL);
    row_t rows         = '0; //NROWS rows with ACC_W bit columns each
    //int   last_row     = NBIT/2;         // the position of the row NBIT/2 + 1
    // int   last_row     = NROWS-1;
    // int   starting_bit = 0;
    // int   end_bit      = 0;

    int nrows_per_mul = IN_W/2 + 1; // pps and one correction vector for each mult 


    loop_for_mult_blocks: for (int block = 0; block <= NUM_MUL-1; block++) begin
      
      int starting_row = block * nrows_per_mul; // starting row position for this iteration for this mult block
      int   last_row     = IN_W/2 + starting_row;
      int   starting_bit = 0;
      int   end_bit      = 0;

      loop_rows: for (int ro = 0; ro <= (IN_W/2-1); ro++) begin
        starting_bit = ro*2;
        end_bit      = ro*2+IN_W;
        loop_columns: for (int col = starting_bit; col <= end_bit; col++) begin
          rows[ro + starting_row][col] = 1'b1;
        end
      end

      two_compl_corr_loop: for (int i = 0; i <= ((IN_W-1)/2); i++) begin
        rows[last_row][i*2] = 1'b1; // last row of the block, IN_W/2 + starting_row
      end

      // the 0xAB constant is no longer in every block, it is part of PE_CONST (below)

    end

    // the bias cancellation constant of all blocks, in the correction row of block 0
    // (must match mul_block, which adds PE_CONST to block 0 only)
    pe_const_loop: for (int col = 0; col <= (ACC_W-1); col++) begin
      if (PE_CONST[col] == 1'b1) begin
        rows[IN_W/2][col] = 1'b1;
      end
    end

    // so far the pps and correction vectors are all set. now we need to set 1 for the feedback carry and sum :

    rows[NROWS-2] = '1;
    rows[NROWS-1] = '1; // both have full ACC_W bits, that must be mapped




    return rows;

  endfunction : making_inital_layer



  function automatic full_sys_t constructing_dadda();
    full_sys_t full_system    = '0;
    //int        top_layer_rows = NBIT/2 +1;
    int        top_layer_rows = NROWS;
    sys_t      system         = '0;
    sys_t      FA_matrix      = '0;
    sys_t      HA_matrix      = '0;

    // loop_columns variables declaration
    int count       = 0; //counting nodes
    int count_temp  = 0; //same as count, used in while loop
    int fa_id       = 0; //counts number of FAs
    int ha_flag     = 0; // if we have a ha or not;

    int num_cur_rows     = 0;
    int max_height       = 0;
    int passed_rows_cur  = 0;
    int remaining_cur    = 0;
    int filled_rows_next = 0;
    int C_out_count      = 0; // the sum bits be put after the cout bits from previous layer

    //variables for fa argument position loop
    int node_cnt = 0;
    int roww     = 0;

    //variables for ha argument position loop
    int ha_cnt_temp = 0;
    int ha_row_temp = 0;

    system[NUM_LAYERS_D-1] = making_inital_layer( IN_W, NUM_MUL);

    loop_layers: for (int lev = (NUM_LAYERS_D-1); lev >= 1; lev--) begin

      //reseting C_out_count for the next layer, col0
      C_out_count = 0;

      loop_columns: for (int col = 0; col <= (ACC_W-1); col++) begin

        // reset variables for each column
        count        = 0; //counting nodes
        count_temp   = 0; //same as count, used in while loop
        fa_id        = 0; //counts number of FAs
        ha_flag      = 0; //if we have a ha or not;
        num_cur_rows = num_rows_dadda(lev);
        max_height   = height_dadda(lev-1);

        // getting the number of nodes
        loop_rows: for (int row = 0; row <= (num_cur_rows-1); row++) begin
          if (system[lev][row][col] == 1'b1) begin
            count = count + 1;
          end
        end
        count_temp = count + C_out_count; // counted ones from this layer, plus the C_out of the prev column

        // getting the number of FAs and HA flag
        while (count_temp > max_height) begin
          if (count_temp >= (max_height +2)) begin
            count_temp = count_temp -2;
            fa_id      = fa_id +1;
          end else if (count_temp == (max_height +1)) begin //if we need a HA
            ha_flag    = 1;
            count_temp = count_temp - 1;
          end
        end

        // setting the FA argument positions to one
        loop_setting_FAs: for (int i = 0; i <= (fa_id-1); i++) begin
          node_cnt = 0; // for each FA, we count 3 node
          roww     = 0;
          while (node_cnt < 3) begin
            if (system[lev][roww][col] == 1'b1) begin
              node_cnt                = node_cnt + 1;
              FA_matrix[lev][roww][col] = 1'b1; // setting the arguments positions in fa matrix
              system[lev][roww][col]    = 1'b0; // cleaning the bit
            end
            roww = roww +1;
          end
        end

        //setting HA argument positions
        if (ha_flag == 1) begin
          ha_cnt_temp = 0; //counter for HA arguments
          ha_row_temp = 0; //counter for HA row loop
          while (ha_cnt_temp < 2) begin
            if (system[lev][ha_row_temp][col] == 1'b1) begin
              ha_cnt_temp                      = ha_cnt_temp + 1;
              HA_matrix[lev][ha_row_temp][col] = 1'b1; // setting the arguments positions in HA matrix
              system[lev][ha_row_temp][col]    = 1'b0; // cleaning the bit
            end
            ha_row_temp = ha_row_temp +1;
          end
        end


        // filling Sum bits :
        for (int i = C_out_count; i <= (fa_id + ha_flag + C_out_count - 1); i++) begin
          system[lev-1][i][col] = 1'b1; //S bit
        end

        // using the C_out_count variable as long as it holds the prev layer carry out, for remaining and passing
        passed_rows_cur  = fa_id*3 + ha_flag*2;
        remaining_cur    = count - passed_rows_cur;
        filled_rows_next = fa_id + ha_flag + C_out_count; // plus the c_out of the prev column

        // update the Cout counter for the next loop, also to fill the next col
        C_out_count = fa_id + ha_flag;

        // filling C_out bits, they will be counted in the next loop for col+1
        for (int i = 0; i <= (C_out_count-1); i++) begin
          if (col <= ACC_W-2) begin // testing, if works take it out and see if the tree works fine by itself
            system[lev-1][i][col + 1] = 1'b1; // Co bit
          end
        end


        // as we used count to get remaining, these fields must be set to one
        passing: for (int i = 0; i <= remaining_cur-1; i++) begin
          //system[lev-1][filled_rows+i][col] = system[lev][passed_rows+i][col];
          system[lev-1][filled_rows_next+i][col] = 1'b1;
        end
      end
    end


    full_system[0] = system;
    full_system[1] = HA_matrix;
    full_system[2] = FA_matrix;


    return full_system;

  endfunction : constructing_dadda





  function automatic int fa_count_col_dadda(sys_t FA_matrix, int level, int num_rows_current, int col);
    int count_bit = 0;
    int count_fa  = 0;
    for (int i = 0; i <= (num_rows_current-1); i++) begin
      if (FA_matrix[level][i][col] == 1'b1) begin
        count_bit = count_bit + 1;
        if (count_bit == 3) begin
          count_fa  = count_fa + 1;
          count_bit = 0;
        end
      end
    end
    return count_fa;
  endfunction : fa_count_col_dadda


  function automatic int ha_flag_col_dadda(sys_t HA_matrix, int level, int num_rows_current, int col);
    int count = 0;
    int flag  = 0;

    for (int i = 0; i <= (num_rows_current-1); i++) begin
      if (HA_matrix[level][i][col] == 1'b1) count = count + 1;
    end
    if (!(count <= 2)) begin
      $fatal(1, "ERROR : more than one HA at level: %0d, at the column: %0d", level, col);
    end
    if (count > 0) begin
      flag = 1;
    end else begin
      flag = 0;
    end
    return flag;
  endfunction : ha_flag_col_dadda


  function automatic int num_C_out_from_prev_col(sys_t FA_matrix, sys_t HA_matrix, int lev, int col);
    int num_rows = 0;
    int fa_count = 0;
    int ha_count = 0;
    if (col == 0) begin
      return 0; // no carry in for col0
    end else begin
      // we can have carry from previous layer fa and ha, and from our layer, both from col-1.
      // we should count both when we want to fill the next layer
      num_rows = num_rows_dadda(lev);
      fa_count = fa_count_col_dadda(FA_matrix, lev, num_rows, (col-1));
      ha_count = ha_flag_col_dadda(HA_matrix, lev, num_rows, (col-1));
      return (ha_count + fa_count);
    end
  endfunction : num_C_out_from_prev_col




  function automatic int remaining_counting_func(sys_t remaining_system, int level, int num_rows, int col);
    int count = 0;
    for (int i = 0; i <= (num_rows -1); i++) begin
      if (remaining_system[level][i][col] == 1'b1) begin
        count = count + 1;
      end
    end
    return count;
  endfunction : remaining_counting_func



  // fa_count_col is kept as an argument to match the VHDL signature. In VHDL
  // it sized the returned array; in SV the array has a fixed size (NROWS) and
  // only the first fa_count_col entries are filled.
  function automatic fa_args_t fa_arg_func(sys_t FA_matrix, int num_rows, int fa_count_col, int lev, int col);
    fa_args_t fa_position_array = '0;
    int       count_bit         = 0;
    int       count_fa          = 0;
    for (int i = 0; i <= (num_rows-1); i++) begin
      if (FA_matrix[lev][i][col] == 1'b1) begin
        fa_position_array[count_fa][count_bit] = i;
        count_bit = count_bit +1;
        if (count_bit == 3) begin
          count_fa  = count_fa + 1;
          count_bit = 0;
        end
      end
    end
    return fa_position_array;
  endfunction : fa_arg_func


  function automatic ha_args_t ha_arg_func(sys_t HA_matrix, int num_rows, int lev, int col);
    int       count_bit = 0;
    ha_args_t ha_pos    = '{default: 0};
    for (int i = 0; i <= (num_rows -1); i++) begin
      if (HA_matrix[lev][i][col] == 1'b1) begin
        if (!(count_bit < 2)) begin
          $fatal(1, "ERROR : more than one HA at level: %0d, at the column: %0d", lev, col);
        end
        ha_pos[count_bit] = i;
        count_bit = count_bit + 1;
      end
    end
    return ha_pos;
  endfunction : ha_arg_func


  // rem_count is kept to match the VHDL signature (see fa_arg_func).
  function automatic rem_bit_args_t remaining_bit_pos(sys_t rem_system, int num_rows, int rem_count, int level, int col);
    rem_bit_args_t rem_bit_array = '{default: 0};
    int            count         = 0;

    for (int i = 0; i <= (num_rows -1); i++) begin
      if (rem_system[level][i][col] == 1'b1) begin
        rem_bit_array[count] = i;
        count = count + 1;
      end
    end
    return rem_bit_array;
  endfunction : remaining_bit_pos
