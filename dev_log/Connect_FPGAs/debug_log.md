# First integration

Another UART port is added to board B to support communications with board C which works
but there were issues observed:
1. after unplugging and replugging the TX wire, it takes a few minutes for the readings to show up again and when they do - they come back at a very fast speed
2. The Y reading is lost - there is not enough delay between each transmission of character