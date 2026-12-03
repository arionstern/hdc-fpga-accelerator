library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity pipeline_slave_lite_v1_0_S00_AXI is
  generic (
    -- Width of S_AXI data bus. The lab memory-map interface is 32 bits.
    C_S_AXI_DATA_WIDTH : integer := 32;
    -- Width of S_AXI byte address bus. A 20-bit address selects a 1 MiB aperture.
    C_S_AXI_ADDR_WIDTH : integer := 20
  );
  port (
    -- Global clock and active-low reset.
    S_AXI_ACLK    : in std_logic;
    S_AXI_ARESETN : in std_logic;

    -- AXI4-Lite write-address channel.
    S_AXI_AWADDR  : in std_logic_vector(C_S_AXI_ADDR_WIDTH - 1 downto 0);
    S_AXI_AWPROT  : in std_logic_vector(2 downto 0);
    S_AXI_AWVALID : in std_logic;
    S_AXI_AWREADY : out std_logic;

    -- AXI4-Lite write-data channel.
    S_AXI_WDATA  : in std_logic_vector(C_S_AXI_DATA_WIDTH - 1 downto 0);
    S_AXI_WSTRB  : in std_logic_vector((C_S_AXI_DATA_WIDTH/8) - 1 downto 0);
    S_AXI_WVALID : in std_logic;
    S_AXI_WREADY : out std_logic;

    -- AXI4-Lite write-response channel.
    S_AXI_BRESP  : out std_logic_vector(1 downto 0);
    S_AXI_BVALID : out std_logic;
    S_AXI_BREADY : in std_logic;

    -- AXI4-Lite read-address channel.
    S_AXI_ARADDR  : in std_logic_vector(C_S_AXI_ADDR_WIDTH - 1 downto 0);
    S_AXI_ARPROT  : in std_logic_vector(2 downto 0);
    S_AXI_ARVALID : in std_logic;
    S_AXI_ARREADY : out std_logic;

    -- AXI4-Lite read-data channel.
    S_AXI_RDATA  : out std_logic_vector(C_S_AXI_DATA_WIDTH - 1 downto 0);
    S_AXI_RRESP  : out std_logic_vector(1 downto 0);
    S_AXI_RVALID : out std_logic;
    S_AXI_RREADY : in std_logic
  );
end pipeline_slave_lite_v1_0_S00_AXI;

architecture arch_imp of pipeline_slave_lite_v1_0_S00_AXI is

  -- The canonical interface uses 32-bit words, so AXI byte-address bits
  -- [1:0] are not part of the lab-visible word address.
  constant ADDR_LSB           : positive                                              := 2;
  constant WORD_MEM_ADDR_BITS : positive                                              := C_S_AXI_ADDR_WIDTH - ADDR_LSB;
  constant FULL_WORD_WSTRB    : std_logic_vector((C_S_AXI_DATA_WIDTH/8) - 1 downto 0) :=
  (others => '1');

  -- Independently captured AXI write channels. AXI4-Lite permits AW and W
  -- to arrive in either order.
  signal axi_awaddr  : std_logic_vector(C_S_AXI_ADDR_WIDTH - 1 downto 0);
  signal axi_wdata   : std_logic_vector(C_S_AXI_DATA_WIDTH - 1 downto 0);
  signal axi_wstrb   : std_logic_vector((C_S_AXI_DATA_WIDTH/8) - 1 downto 0);
  signal aw_pending  : std_logic;
  signal w_pending   : std_logic;
  signal axi_awready : std_logic;
  signal axi_wready  : std_logic;
  signal axi_bresp   : std_logic_vector(1 downto 0);
  signal axi_bvalid  : std_logic;

  -- One read may be outstanding. read_pending covers the one-cycle latency
  -- between asserting mmap_rd_en and receiving mmap_rd_data.
  signal axi_arready  : std_logic;
  signal read_pending : std_logic;
  signal read_capture_wait : std_logic;
  signal axi_rdata : std_logic_vector(C_S_AXI_DATA_WIDTH - 1 downto 0);
  signal axi_rresp    : std_logic_vector(1 downto 0);
  signal axi_rvalid   : std_logic;

  -- Lab-facing, 32-bit word-addressed memory-map interface.
  signal mmap_rst     : std_logic;
  signal mmap_wr_en   : std_logic;
  signal mmap_wr_addr : std_logic_vector(WORD_MEM_ADDR_BITS - 1 downto 0);
  signal mmap_wr_data : std_logic_vector(C_S_AXI_DATA_WIDTH - 1 downto 0);
  signal mmap_rd_en   : std_logic;
  signal mmap_rd_addr : std_logic_vector(WORD_MEM_ADDR_BITS - 1 downto 0);
  signal mmap_rd_data : std_logic_vector(C_S_AXI_DATA_WIDTH - 1 downto 0);

begin

  assert C_S_AXI_DATA_WIDTH = 32
  report "The lab memory-map interface requires a 32-bit AXI4-Lite data bus"
    severity failure;

  assert C_S_AXI_ADDR_WIDTH > ADDR_LSB
  report "The AXI4-Lite address bus is too narrow for word addressing"
    severity failure;

  -- AXI output connections.
  S_AXI_AWREADY <= axi_awready;
  S_AXI_WREADY  <= axi_wready;
  S_AXI_BRESP   <= axi_bresp;
  S_AXI_BVALID  <= axi_bvalid;
  S_AXI_ARREADY <= axi_arready;
  S_AXI_RDATA   <= axi_rdata;
  S_AXI_RRESP   <= axi_rresp;
  S_AXI_RVALID  <= axi_rvalid;

  -- Do not accept another write until both channels of the current write
  -- have arrived and its response has completed.
  axi_awready <= S_AXI_ARESETN and not aw_pending and not axi_bvalid;
  axi_wready  <= S_AXI_ARESETN and not w_pending and not axi_bvalid;

  -- Preserve every lab-visible word-address bit: AXI byte address [19:2]
  -- becomes the 18-bit mmap address when C_S_AXI_ADDR_WIDTH is 20.
  mmap_wr_addr <= axi_awaddr(C_S_AXI_ADDR_WIDTH - 1 downto ADDR_LSB);
  mmap_wr_data <= axi_wdata;

  -- Write-channel capture, memory-map request, and AXI response generation.
  process (S_AXI_ACLK)
  begin
    if rising_edge(S_AXI_ACLK) then
      if S_AXI_ARESETN = '0' then
        axi_awaddr <= (others => '0');
        axi_wdata  <= (others => '0');
        axi_wstrb  <= (others => '0');
        aw_pending <= '0';
        w_pending  <= '0';
        mmap_wr_en <= '0';
        axi_bresp  <= "00";
        axi_bvalid <= '0';
      else
        -- Memory-map enables are single-cycle pulses.
        mmap_wr_en <= '0';

        if axi_bvalid = '1' then
          if S_AXI_BREADY = '1' then
            axi_bvalid <= '0';
          end if;
        else
          if axi_awready = '1' and S_AXI_AWVALID = '1' then
            axi_awaddr <= S_AXI_AWADDR;
            aw_pending <= '1';
          end if;

          if axi_wready = '1' and S_AXI_WVALID = '1' then
            axi_wdata <= S_AXI_WDATA;
            axi_wstrb <= S_AXI_WSTRB;
            w_pending <= '1';
          end if;

          -- The pending flags are set on channel handshakes. Waiting until
          -- the following cycle guarantees that the captured address, data,
          -- and strobes are stable before the memory-map request is issued.
          if aw_pending = '1' and w_pending = '1' then
            aw_pending <= '0';
            w_pending  <= '0';
            axi_bvalid <= '1';

            -- The legacy lab memory-map contract has no byte-strobe signal.
            -- Full 32-bit writes are supported; unsupported partial writes
            -- have no side effect and receive an AXI SLVERR response.
            if axi_wstrb = FULL_WORD_WSTRB then
              mmap_wr_en <= '1';
              axi_bresp  <= "00"; -- OKAY
            else
              axi_bresp <= "10"; -- SLVERR
            end if;
          end if;
        end if;
      end if;
    end if;
  end process;

  -- A new read address is accepted only when no request or response is
  -- outstanding.
  axi_arready <= S_AXI_ARESETN and not read_pending and not read_capture_wait and not axi_rvalid;

  -- Read request and response generation. The wrapper registers its response;
  -- wait one additional cycle before latching that response into AXI RDATA.
  -- The AXI register then remains unchanged for the entire RVALID interval.
  process (S_AXI_ACLK)
  begin
    if rising_edge(S_AXI_ACLK) then
      if S_AXI_ARESETN = '0' then
        mmap_rd_en   <= '0';
        mmap_rd_addr <= (others => '0');
        read_pending <= '0';
        read_capture_wait <= '0';
        axi_rdata <= (others => '0');
        axi_rresp    <= "00";
        axi_rvalid   <= '0';
      else
        -- Memory-map enables are single-cycle pulses.
        mmap_rd_en <= '0';

        if axi_rvalid = '1' then
          if S_AXI_RREADY = '1' then
            axi_rvalid <= '0';
          end if;
        elsif read_capture_wait = '1' then
          read_capture_wait <= '0';
          axi_rdata  <= mmap_rd_data;
          axi_rresp  <= "00"; -- OKAY
          axi_rvalid <= '1';
        elsif read_pending = '1' then
          -- Allow the registered memory-map response a complete cycle to
          -- settle before capturing it into the AXI response register.
          read_pending <= '0';
          read_capture_wait <= '1';
        elsif axi_arready = '1' and S_AXI_ARVALID = '1' then
          mmap_rd_addr <= S_AXI_ARADDR(C_S_AXI_ADDR_WIDTH - 1 downto ADDR_LSB);
          mmap_rd_en   <= '1';
          read_pending <= '1';
        end if;
      end if;
    end if;
  end process;

  mmap_rst <= not S_AXI_ARESETN;

  -- Preserve the complete 18-bit Lab 4 word-addressed memory-map boundary.
  U_WRAPPER : entity work.wrapper
    port map
    (
      clk => S_AXI_ACLK,
      rst => mmap_rst,

      mmap_wr_en   => mmap_wr_en,
      mmap_wr_addr => mmap_wr_addr,
      mmap_wr_data => mmap_wr_data,

      mmap_rd_en   => mmap_rd_en,
      mmap_rd_addr => mmap_rd_addr,
      mmap_rd_data => mmap_rd_data
    );

end arch_imp;
