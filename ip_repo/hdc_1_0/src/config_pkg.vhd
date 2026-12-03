-- Greg Stitt
-- University of Florida

library ieee;
  use ieee.std_logic_1164.all;
  use ieee.numeric_std.all;

package config_pkg is

  constant C_MMAP_ADDR_WIDTH : positive := 18;
  constant C_MMAP_DATA_WIDTH : positive := 32;

  subtype mmap_addr_range is natural range C_MMAP_ADDR_WIDTH - 1 downto 0;

  subtype mmap_data_range is natural range C_MMAP_DATA_WIDTH - 1 downto 0;

end package config_pkg;
