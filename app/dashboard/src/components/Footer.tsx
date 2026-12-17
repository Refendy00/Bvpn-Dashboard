import { Box, BoxProps, Link, Text } from "@chakra-ui/react";
import { REPO_URL } from "constants/Project";
import { useDashboard } from "contexts/DashboardContext";
import { FC } from "react";

export const Footer: FC<BoxProps> = (props) => {
  const { version } = useDashboard();
  return (
    <Box as="footer" w="full" pt={6} pb={2} textAlign="center" {...props}>
      <Text
        fontSize="12px"
        lineHeight="16px"
        letterSpacing="0.1px"
        color="#6E748A"
        _dark={{ color: "#8F8FA0" }}
      >
        <Link
          href={REPO_URL}
          isExternal
          color="#5865F2"
          _dark={{ color: "#BEC2FF" }}
          fontWeight="600"
        >
          Bvpn
        </Link>{" "}
        {`v${version || "1.0.11"}`}
      </Text>
    </Box>
  );
};
